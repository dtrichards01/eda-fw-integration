package main

import (
	"encoding/json"

	"github.com/eda-labs/firewall/internal/probe"
	"github.com/eda-labs/firewall/internal/status"
)

func splitNICs(nics []status.InterfaceSpec) (live, deleting []status.InterfaceSpec) {
	for _, nic := range nics {
		if nic.Deleting {
			deleting = append(deleting, nic)
			continue
		}
		live = append(live, nic)
	}
	return live, deleting
}

// vendorConfig is true when the collector writes this NIC. Configure
// Firewall off is observe only.
func vendorConfig(nic status.InterfaceSpec) bool {
	return nic.ConfigureFirewall && nic.Name != "" && nic.Address != ""
}

func managedServices(nic status.InterfaceSpec) []probe.ManagedService {
	if !nic.Advanced {
		return nil
	}
	out := make([]probe.ManagedService, 0, len(nic.Services))
	for _, svc := range nic.Services {
		if !svc.Ready() {
			continue
		}
		out = append(out, probe.ManagedService{
			VirtualNetwork: svc.VirtualNetwork,
			Interface:      status.ServiceInterface(svc.VNI),
			EVI:            svc.EVI,
			Tenant:         svc.Tenant,
		})
	}
	return out
}

func asManaged(nic status.InterfaceSpec) (probe.ManagedNIC, bool) {
	item := probe.ManagedNIC{
		CRName:    nic.CRName,
		Name:      probe.PushedName(nic.Name, nic.Vlan),
		Address:   nic.Address,
		Zone:      nic.Zone,
		Tenant:    nic.Tenant,
		Configure: nic.ConfigureFirewall,
		Vlan:      nic.Vlan,
		Mode:      nic.BGPMode,
		LocalAS:   nic.LocalAS,
		PeerAS:    nic.PeerAS,
		EVPN:      nic.HasFamily("evpn") && nic.Advanced,
		Advertise: advertised(nic),
		Services:  managedServices(nic),
	}
	if nic.Advanced {
		item.VTEP = nic.VTEP
	}
	if hasSession(nic) {
		gateway, _, err := fabricPeer(nic)
		if err == nil {
			item.Gateway = gateway
		}
	}
	if !vendorConfig(nic) {
		return item, false
	}
	return item, true
}

// pendingWithdraw is what to remove from the firewall: recorded NICs whose
// interface is gone or deleting, and services or a VTEP advertisement that
// a live interface no longer has.
func pendingWithdraw(remembered []probe.ManagedNIC, live, deleting []status.InterfaceSpec) []probe.ManagedNIC {
	liveNow := map[string]status.InterfaceSpec{}
	for _, nic := range live {
		if nic.CRName != "" {
			liveNow[nic.CRName] = nic
		}
	}
	seen := map[string]bool{}
	out := make([]probe.ManagedNIC, 0)
	for _, old := range remembered {
		if old.CRName == "" || seen[old.CRName] {
			continue
		}
		if nic, ok := liveNow[old.CRName]; ok {
			if gone, ok := droppedParts(old, nic); ok {
				out = append(out, gone)
				seen[old.CRName] = true
			}
			continue
		}
		out = append(out, old)
		seen[old.CRName] = true
	}
	for _, nic := range deleting {
		if nic.CRName == "" || seen[nic.CRName] {
			continue
		}
		item, ok := asManaged(nic)
		if !ok {
			continue
		}
		out = append(out, item)
		seen[nic.CRName] = true
	}
	return out
}

// droppedParts is the services and advertisement recorded on a live
// interface that it no longer asks for. Observe-only interfaces keep what
// the firewall has, so they drop nothing.
func droppedParts(old probe.ManagedNIC, nic status.InterfaceSpec) (probe.ManagedNIC, bool) {
	if !vendorConfig(nic) {
		return probe.ManagedNIC{}, false
	}
	gone := probe.ManagedNIC{CRName: old.CRName, Name: old.Name, Tenant: old.Tenant}
	for _, svc := range old.Services {
		if !keepService(svc, nic) {
			gone.Services = append(gone.Services, svc)
		}
	}
	if old.Advertise != "" && old.Advertise != advertised(nic) {
		gone.Advertise = old.Advertise
	}
	// A changed VTEP address is rewritten in place; only removal deletes
	// the loopback.
	if old.VTEP != "" && (!nic.Advanced || nic.VTEP == "") {
		gone.VTEP = old.VTEP
	}
	// Palo Alto keeps a second address on the port when the address
	// changes, and FortiGate keys neighbors by address.
	if old.Configure && old.Address != "" && old.Address != nic.Address && old.Name == probe.PushedName(nic.Name, nic.Vlan) {
		gone.StaleAddress = old.Address
		gone.Vlan = old.Vlan
	}
	if old.Gateway != "" && hasSession(nic) {
		if gateway, _, err := fabricPeer(nic); err == nil && gateway != old.Gateway {
			gone.StaleGateway = old.Gateway
		}
	}
	return gone, len(gone.Services) > 0 || gone.Advertise != "" || gone.VTEP != "" || gone.StaleAddress != "" || gone.StaleGateway != ""
}

// keepService is true while the interface still lists the service's virtual
// network and it either resolves to the same VXLAN and EVI or cannot be
// resolved right now.
func keepService(old probe.ManagedService, nic status.InterfaceSpec) bool {
	if !nic.Advanced {
		return false
	}
	for _, svc := range nic.Services {
		if svc.VirtualNetwork != old.VirtualNetwork {
			continue
		}
		if !svc.Ready() {
			return true
		}
		return status.ServiceInterface(svc.VNI) == old.Interface && svc.EVI == old.EVI && svc.Tenant == old.Tenant
	}
	return false
}

// carryUnresolved keeps recorded services that a live interface still lists
// but could not resolve this poll, so a later removal still withdraws them.
func carryUnresolved(next, remembered []probe.ManagedNIC, live []status.InterfaceSpec) []probe.ManagedNIC {
	byCR := map[string]status.InterfaceSpec{}
	for _, nic := range live {
		byCR[nic.CRName] = nic
	}
	oldByCR := map[string]probe.ManagedNIC{}
	for _, old := range remembered {
		oldByCR[old.CRName] = old
	}
	for i := range next {
		old, ok := oldByCR[next[i].CRName]
		if !ok {
			continue
		}
		nic := byCR[next[i].CRName]
		for _, svc := range old.Services {
			if keepService(svc, nic) && !hasManaged(next[i].Services, svc.VirtualNetwork) {
				next[i].Services = append(next[i].Services, svc)
			}
		}
	}
	return next
}

func hasManaged(services []probe.ManagedService, vnet string) bool {
	for _, svc := range services {
		if svc.VirtualNetwork == vnet {
			return true
		}
	}
	return false
}

func managedNow(live []status.InterfaceSpec) []probe.ManagedNIC {
	out := make([]probe.ManagedNIC, 0)
	for _, nic := range live {
		item, ok := asManaged(nic)
		if ok {
			out = append(out, item)
		}
	}
	return out
}

func loadPushed(raw string) ([]probe.ManagedNIC, bool) {
	if raw == "" {
		return nil, false
	}
	var out []probe.ManagedNIC
	if err := json.Unmarshal([]byte(raw), &out); err != nil {
		return nil, true
	}
	return out, false
}
