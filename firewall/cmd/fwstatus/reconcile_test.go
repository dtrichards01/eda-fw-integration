package main

import (
	"testing"

	"github.com/eda-labs/firewall/internal/probe"
	"github.com/eda-labs/firewall/internal/status"
)

func TestPendingWithdrawKeepsLiveAndRemovesDeleted(t *testing.T) {
	remembered := []probe.ManagedNIC{
		{CRName: "inside", Name: "ethernet1/1", Gateway: "10.31.1.254", Mode: "ebgp", Configure: true, Tenant: "vsys1"},
		{CRName: "outside", Name: "ethernet1/2", Gateway: "10.31.2.254", Mode: "ebgp", Tenant: "vsys1"},
		{CRName: "gone", Name: "port2", Gateway: "10.21.0.254", Mode: "ebgp", Tenant: "customer", Configure: true},
	}
	live := []status.InterfaceSpec{{
		CRName: "inside", Name: "ethernet1/1", Address: "10.31.1.1/24", ConfigureFirewall: true, BGPMode: "ebgp", LocalAS: 65001, PeerAS: 65100,
	}}
	deleting := []status.InterfaceSpec{{
		CRName: "outside", Name: "ethernet1/2", Address: "10.31.2.1/24", Deleting: true, BGPMode: "ebgp", LocalAS: 65001, PeerAS: 65100,
	}}
	got := pendingWithdraw(remembered, live, deleting)
	if len(got) != 2 {
		t.Fatalf("want 2, got %#v", got)
	}
	names := map[string]probe.ManagedNIC{}
	for _, item := range got {
		names[item.CRName] = item
	}
	if _, ok := names["inside"]; ok {
		t.Fatal("live interface was withdrawn")
	}
	if names["outside"].Gateway != "10.31.2.254" {
		t.Fatalf("deleting interface lost the pushed gateway: %#v", names["outside"])
	}
	if names["gone"].Tenant != "customer" || names["gone"].Name != "port2" {
		t.Fatalf("deleted interface: %#v", names["gone"])
	}
}

func advancedNIC(services ...status.Service) status.InterfaceSpec {
	return status.InterfaceSpec{
		CRName: "fortigate-2-local", Name: "port2", Address: "10.23.0.1/24", ConfigureFirewall: true,
		Advanced: true, BGPMode: "ebgp", LocalAS: 102, PeerAS: 65202, Services: services,
	}
}

func ready(vnet string, vni, evi int) status.Service {
	return status.Service{VirtualNetwork: vnet, Address: "10.208.0.1/24", VNI: vni, EVI: evi, RouteTarget: "1:108"}
}

func TestObserveOnlyWritesNothing(t *testing.T) {
	nic := status.InterfaceSpec{
		CRName: "watch", Name: "port2", Address: "10.21.0.1/24", BGPMode: "ebgp", LocalAS: 65001, PeerAS: 65201,
	}
	if vendorConfig(nic) {
		t.Fatal("observe-only interface counted as vendor config")
	}
	if got := configuredSessions([]status.InterfaceSpec{nic}); len(got) != 0 {
		t.Fatalf("observe-only interface pushed BGP: %#v", got)
	}
	if got := configuredNICs([]status.InterfaceSpec{nic}); len(got) != 0 {
		t.Fatalf("observe-only interface pushed the NIC: %#v", got)
	}
	if got := managedNow([]status.InterfaceSpec{nic}); len(got) != 0 {
		t.Fatalf("observe-only interface was recorded: %#v", got)
	}
}

func TestAdvancedSessionCarriesFamiliesAndVTEP(t *testing.T) {
	nic := advancedNIC()
	nic.Families = []string{"evpn"}
	got := configuredSessions([]status.InterfaceSpec{nic})
	if len(got) != 1 || got[0].IPv4 || !got[0].EVPN || got[0].Advertise != "" {
		t.Fatalf("evpn only: %#v", got)
	}
	nic.Families = nil
	got = configuredSessions([]status.InterfaceSpec{nic})
	if len(got) != 1 || !got[0].IPv4 || !got[0].EVPN || got[0].Advertise != "10.23.0.0/24" {
		t.Fatalf("default families: %#v", got)
	}
}

func TestTransitLinkSessionPeersWithTheOtherHost(t *testing.T) {
	nic := status.InterfaceSpec{
		CRName: "palo-alto-inside", Name: "ethernet1/1", Address: "10.31.11.2/30", ConfigureFirewall: true,
		BGPMode: "ebgp", LocalAS: 65011, PeerAS: 65100,
	}
	got := configuredSessions([]status.InterfaceSpec{nic})
	if len(got) != 1 || got[0].Gateway != "10.31.11.1" || got[0].Neighbor != "10.31.11.2" {
		t.Fatalf("/30 session: %#v", got)
	}
	nic.PeerIP = "10.31.11.3"
	got = configuredSessions([]status.InterfaceSpec{nic})
	if len(got) != 1 || got[0].Gateway != "10.31.11.3" || got[0].Neighbor != "10.31.11.2" {
		t.Fatalf("peer IP override: %#v", got)
	}
	if item, _ := asManaged(nic); item.Gateway != "10.31.11.3" {
		t.Fatalf("recorded gateway %q, want the override", item.Gateway)
	}
}

func TestReaddressedInterfaceWithdrawsTheOldAddressAndPeer(t *testing.T) {
	remembered := []probe.ManagedNIC{{
		CRName: "palo-alto-inside", Name: "ethernet1/1", Address: "10.31.1.1/24", Configure: true,
		Mode: "ebgp", Gateway: "10.31.1.254", Zone: "inside", Tenant: "vsys1",
	}}
	nic := status.InterfaceSpec{
		CRName: "palo-alto-inside", Name: "ethernet1/1", Address: "10.31.11.2/30", ConfigureFirewall: true,
		Zone: "inside", Tenant: "vsys1", BGPMode: "ebgp", LocalAS: 65011, PeerAS: 65100,
	}
	got := pendingWithdraw(remembered, []status.InterfaceSpec{nic}, nil)
	if len(got) != 1 || got[0].StaleAddress != "10.31.1.1/24" || got[0].StaleGateway != "10.31.1.254" {
		t.Fatalf("withdraw %#v", got)
	}
	if got[0].Configure || got[0].Mode != "" || got[0].Zone != "" {
		t.Fatalf("withdraw would remove the live interface: %#v", got[0])
	}
	remembered[0].Address, remembered[0].Gateway = "10.31.11.2/30", "10.31.11.1"
	if got := pendingWithdraw(remembered, []status.InterfaceSpec{nic}, nil); len(got) != 0 {
		t.Fatalf("unchanged interface withdrew %#v", got)
	}
}

func TestServicesNeedTheBridgeDomain(t *testing.T) {
	unresolved := status.Service{VirtualNetwork: "fg2-remote", Address: "10.207.0.1/24", Message: "no bridge domain"}
	got := configuredServices([]status.InterfaceSpec{advancedNIC(ready("fg2-local", 208, 108), unresolved)})
	if len(got) != 1 || got[0].VNI != 208 || got[0].Source != "port2" || got[0].RouteTarget != "1:108" {
		t.Fatalf("services %#v", got)
	}
}

func TestRemovedServiceIsWithdrawnFromLiveInterface(t *testing.T) {
	remembered := []probe.ManagedNIC{{
		CRName: "fortigate-2-local", Name: "port2", Configure: true, Advertise: "10.23.0.0/24",
		Services: []probe.ManagedService{
			{VirtualNetwork: "fg2-local", Interface: "vxlan208", EVI: 108},
			{VirtualNetwork: "fg2-remote", Interface: "vxlan207", EVI: 107},
		},
	}}
	live := []status.InterfaceSpec{advancedNIC(ready("fg2-local", 208, 108))}
	got := pendingWithdraw(remembered, live, nil)
	if len(got) != 1 || len(got[0].Services) != 1 || got[0].Services[0].Interface != "vxlan207" {
		t.Fatalf("withdraw %#v", got)
	}
	if got[0].Configure || got[0].Mode != "" || got[0].Advertise != "" {
		t.Fatalf("withdraw touched the NIC: %#v", got[0])
	}
}

func TestUnresolvedServiceIsKept(t *testing.T) {
	remembered := []probe.ManagedNIC{{
		CRName: "fortigate-2-local", Name: "port2", Configure: true,
		Services: []probe.ManagedService{{VirtualNetwork: "fg2-local", Interface: "vxlan208", EVI: 108}},
	}}
	live := []status.InterfaceSpec{advancedNIC(status.Service{VirtualNetwork: "fg2-local", Message: "read bridge domains: timeout"})}
	if got := pendingWithdraw(remembered, live, nil); len(got) != 0 {
		t.Fatalf("unresolved service was withdrawn: %#v", got)
	}
	next := carryUnresolved(managedNow(live), remembered, live)
	if len(next) != 1 || len(next[0].Services) != 1 || next[0].Services[0].Interface != "vxlan208" {
		t.Fatalf("record lost the service: %#v", next)
	}
}

func TestObserveOnlyKeepsWhatTheFirewallHas(t *testing.T) {
	remembered := []probe.ManagedNIC{{
		CRName: "fortigate-2-local", Name: "port2", Configure: true,
		Services: []probe.ManagedService{{VirtualNetwork: "fg2-local", Interface: "vxlan208", EVI: 108}},
	}}
	nic := advancedNIC()
	nic.ConfigureFirewall = false
	if got := pendingWithdraw(remembered, []status.InterfaceSpec{nic}, nil); len(got) != 0 {
		t.Fatalf("observe-only interface withdrew config: %#v", got)
	}
}

func TestVTEPSourcesServicesAndIsAdvertised(t *testing.T) {
	nic := advancedNIC(ready("fg2-local", 208, 108))
	nic.VTEP = "10.252.0.2/32"
	svcs := configuredServices([]status.InterfaceSpec{nic})
	if len(svcs) != 1 || svcs[0].Source != probe.VTEPLoopback || svcs[0].VTEP != "10.252.0.2/32" {
		t.Fatalf("services %#v", svcs)
	}
	sessions := configuredSessions([]status.InterfaceSpec{nic})
	if len(sessions) != 1 || sessions[0].Interface != "port2" || sessions[0].Advertise != "10.252.0.2/32" {
		t.Fatalf("sessions %#v", sessions)
	}
	if got := managedNow([]status.InterfaceSpec{nic}); len(got) != 1 || got[0].VTEP != "10.252.0.2/32" {
		t.Fatalf("record %#v", got)
	}
}

func TestAddingVTEPWithdrawsTheSubnet(t *testing.T) {
	remembered := []probe.ManagedNIC{{CRName: "fortigate-2-local", Name: "port2", Configure: true, Advertise: "10.23.0.0/24"}}
	nic := advancedNIC()
	nic.VTEP = "10.252.0.2/32"
	got := pendingWithdraw(remembered, []status.InterfaceSpec{nic}, nil)
	if len(got) != 1 || got[0].Advertise != "10.23.0.0/24" || got[0].VTEP != "" {
		t.Fatalf("withdraw %#v", got)
	}
}

func TestRemovedVTEPDeletesTheLoopback(t *testing.T) {
	remembered := []probe.ManagedNIC{{
		CRName: "fortigate-2-local", Name: "port2", Configure: true, Advertise: "10.252.0.2/32", VTEP: "10.252.0.2/32",
	}}
	got := pendingWithdraw(remembered, []status.InterfaceSpec{advancedNIC()}, nil)
	if len(got) != 1 || got[0].VTEP != "10.252.0.2/32" || got[0].Advertise != "10.252.0.2/32" {
		t.Fatalf("withdraw %#v", got)
	}
	nic := advancedNIC()
	nic.VTEP = "10.252.0.3/32"
	got = pendingWithdraw(remembered, []status.InterfaceSpec{nic}, nil)
	if len(got) != 1 || got[0].VTEP != "" || got[0].Advertise != "10.252.0.2/32" {
		t.Fatalf("changed VTEP deleted the loopback: %#v", got)
	}
}
