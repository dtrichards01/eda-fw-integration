package status

import "testing"

func TestBuildAPIUp(t *testing.T) {
	nics := []InterfaceSpec{{
		CRName:         "palo-alto-inside",
		Name:           "ethernet1/1",
		Side:           "inside",
		Address:        "10.31.1.1/24",
		Enabled:        true,
		Node:           "leaf1",
		LeafInterface:  "ethernet-1-4",
		VirtualNetwork: "pan-inside",
		Attachment:     "leaf1-ethernet-1-4",
	}}
	probe := Probe{
		Reachable: true,
		Attempted: true,
		APIOk:     true,
		Version:   "11.2.3-h3",
		License:   "not-required",
		Ifaces:    []Observation{{Name: "ethernet1/1", Address: "10.31.1.1/24", Oper: "up"}},
	}
	fw, per := Build("paloalto", "2026-10-03T00:00:00Z", nics, probe)
	if fw.OperationalState != "Up" || fw.Health != 100 || fw.EndpointType != "external-endpoint" {
		t.Fatalf("firewall status: %+v", fw)
	}
	if fw.Networking[0].VirtualNetwork != "pan-inside" || fw.Networking[0].OperationalState != "Up" {
		t.Fatalf("networking: %+v", fw.Networking[0])
	}
	if per["palo-alto-inside"].AttachmentName != "leaf1-ethernet-1-4" {
		t.Fatalf("interface status: %+v", per["palo-alto-inside"])
	}
}

func TestBuildUnreachable(t *testing.T) {
	fw, per := Build("fortinet", "t", []InterfaceSpec{{CRName: "fg", Name: "port2"}}, Probe{Attempted: true})
	if fw.OperationalState != "Down" || fw.Health != 0 || fw.Reachable {
		t.Fatalf("firewall status: %+v", fw)
	}
	if per["fg"].OperationalState != "Down" {
		t.Fatalf("interface status: %+v", per["fg"])
	}
}

func TestBuildCredentialsMissing(t *testing.T) {
	fw, _ := Build("fortinet", "t", nil, Probe{})
	if fw.OperationalState != "Unknown" || fw.Health != 0 || fw.Message != "API credentials required" {
		t.Fatalf("firewall status: %+v", fw)
	}
}

func TestBuildInterfaceDown(t *testing.T) {
	nics := []InterfaceSpec{
		{CRName: "a", Name: "port2", Enabled: true},
		{CRName: "b", Name: "port3", Enabled: true},
	}
	probe := Probe{
		Reachable: true,
		Attempted: true,
		APIOk:     true,
		Ifaces: []Observation{
			{Name: "port2", Oper: "up"},
			{Name: "port3", Oper: "down"},
		},
	}
	fw, per := Build("fortinet", "t", nics, probe)
	if fw.OperationalState != "Degraded" || fw.Health != 70 {
		t.Fatalf("firewall status: %+v", fw)
	}
	if per["b"].OperationalState != "Down" || per["a"].OperationalState != "Up" {
		t.Fatalf("per nic: %+v", per)
	}
}

func TestBuildBGPEstablished(t *testing.T) {
	nics := []InterfaceSpec{{
		CRName:  "palo-alto-inside",
		Name:    "ethernet1/1",
		Address: "10.31.1.1/24",
		Enabled: true,
		BGPMode: "ebgp",
		LocalAS: 65001,
		PeerAS:  65100,
	}}
	probe := Probe{
		Reachable: true,
		Attempted: true,
		APIOk:     true,
		Ifaces:    []Observation{{Name: "ethernet1/1", Address: "10.31.1.1/24", Oper: "up"}},
		BGP:       []Session{{Neighbor: "10.31.1.254", State: "Established", Mode: "ebgp"}},
	}
	fw, per := Build("paloalto", "t", nics, probe)
	if per["palo-alto-inside"].OperationalState != "Up" || per["palo-alto-inside"].Message != "BGP established" {
		t.Fatalf("interface status: %+v", per["palo-alto-inside"])
	}
	if fw.OperationalState != "Up" || fw.Networking[0].OperationalState != "Up" {
		t.Fatalf("firewall status: %+v", fw)
	}
}

func TestBuildBGPNotEstablished(t *testing.T) {
	nics := []InterfaceSpec{{
		CRName:  "fortigate-inside",
		Name:    "port2",
		Address: "10.21.0.1/24",
		Enabled: true,
		BGPMode: "ebgp",
	}}
	probe := Probe{
		Reachable: true,
		Attempted: true,
		APIOk:     true,
		Ifaces:    []Observation{{Name: "port2", Address: "10.21.0.1/24", Oper: "up"}},
		BGP:       []Session{{Neighbor: "10.21.0.254", State: "Active", Mode: "ebgp"}},
	}
	fw, per := Build("fortinet", "t", nics, probe)
	if per["fortigate-inside"].OperationalState != "Degraded" || per["fortigate-inside"].Message != "BGP 10.21.0.254 Active" {
		t.Fatalf("interface status: %+v", per["fortigate-inside"])
	}
	if fw.OperationalState != "Degraded" || fw.Health != 80 || fw.HealthReason != "port2: BGP 10.21.0.254 Active" {
		t.Fatalf("firewall status: %+v", fw)
	}
}

func TestHealthReason(t *testing.T) {
	up := Probe{Reachable: true, Attempted: true, APIOk: true, Ifaces: []Observation{{Name: "port2", Address: "10.21.0.1/24", Oper: "up"}}}
	nics := []InterfaceSpec{
		{CRName: "a", Name: "port2", Address: "10.21.0.1/24", Enabled: true},
		{CRName: "b", Name: "port3", Address: "10.22.0.1/24", Enabled: true},
	}
	if fw, _ := Build("fortinet", "t", nics[:1], up); fw.Health != 100 || fw.HealthReason != "" {
		t.Fatalf("healthy %+v", fw)
	}
	down := up
	down.Ifaces = append([]Observation{}, up.Ifaces...)
	down.Ifaces = append(down.Ifaces, Observation{Name: "port3", Oper: "down"})
	if fw, _ := Build("fortinet", "t", nics, down); fw.Health != 70 || fw.HealthReason != "port3: down" {
		t.Fatalf("down NIC %+v", fw)
	}
	failed := Probe{Reachable: true, Attempted: true}
	if fw, _ := Build("fortinet", "t", nics, failed); fw.Health != 40 || fw.HealthReason != "API login failed" {
		t.Fatalf("login failed %+v", fw)
	}
}

func TestBuildBGPUnsetIgnoresSessions(t *testing.T) {
	nics := []InterfaceSpec{{
		CRName:  "fortigate-2-local",
		Name:    "port2",
		Address: "10.23.0.1/24",
		Enabled: true,
	}}
	probe := Probe{
		Reachable: true,
		Attempted: true,
		APIOk:     true,
		Ifaces:    []Observation{{Name: "port2", Address: "10.23.0.1/24", Oper: "up"}},
		BGP:       []Session{{Neighbor: "10.23.0.254", State: "Idle"}},
	}
	_, per := Build("fortinet", "t", nics, probe)
	if per["fortigate-2-local"].OperationalState != "Up" || per["fortigate-2-local"].Message != "" {
		t.Fatalf("interface status: %+v", per["fortigate-2-local"])
	}
}

func TestBuildAddressMismatch(t *testing.T) {
	nics := []InterfaceSpec{{
		CRName:  "fortigate-inside",
		Name:    "port2",
		Address: "10.21.0.1/24",
		Zone:    "inside",
		Enabled: true,
	}}
	probe := Probe{
		Reachable: true,
		Attempted: true,
		APIOk:     true,
		Ifaces:    []Observation{{Name: "port2", Address: "10.21.0.2/24", Oper: "up", Zone: "inside"}},
	}
	_, per := Build("fortinet", "t", nics, probe)
	if per["fortigate-inside"].OperationalState != "Degraded" || per["fortigate-inside"].Message != "address 10.21.0.2/24" {
		t.Fatalf("interface status: %+v", per["fortigate-inside"])
	}
}
