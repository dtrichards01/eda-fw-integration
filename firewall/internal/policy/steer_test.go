package policy

import (
	"net/netip"
	"testing"
)

// steerEDA is pan-inside on router pan-inside-vrf: the RED IRB subnet, the
// Palo Alto transit link, and a routed host2 subnet, plus pan-outside on its
// own router.
func steerEDA() EDAView {
	v := taggedEDA()
	v.Subnets = []Subnet{
		{VirtualNetwork: "pan-inside", BridgeDomain: "pan-inside", Prefix: netip.MustParsePrefix("10.31.1.0/24"),
			Gateway: "irbinterface/pan-inside-gw", Router: "pan-inside-vrf"},
		{VirtualNetwork: "pan-inside", Attachment: "routedinterface/pan-inside-transit", Prefix: netip.MustParsePrefix("10.31.11.0/30"),
			Gateway: "routedinterface/pan-inside-transit", Router: "pan-inside-vrf"},
		{VirtualNetwork: "pan-inside", Attachment: "routedinterface/pan-inside-host2", Prefix: netip.MustParsePrefix("10.31.13.0/30"),
			Gateway: "routedinterface/pan-inside-host2", Router: "pan-inside-vrf"},
		{VirtualNetwork: "pan-outside", BridgeDomain: "pan-outside", Prefix: netip.MustParsePrefix("10.31.2.0/24"),
			Gateway: "irbinterface/pan-outside-gw", Router: "pan-outside-vrf"},
	}
	v.Hops = []Hop{{Interface: "palo-alto-inside", Node: "srl-leaf-1", Address: netip.MustParseAddr("10.31.11.2")}}
	return v
}

func watchSnapshot(t *testing.T, src, dst string, tags ...string) Snapshot {
	snap := alignedSnapshot(t)
	snap.Addresses["eda-host2-subnet"] = Address{Name: "eda-host2-subnet", Kind: "ip-netmask", Value: "10.31.13.0/30"}
	snap.Groups["eda-host2"] = AddressGroup{Name: "eda-host2", Static: []string{"eda-host2-subnet"}}
	snap.Addresses["eda-transit"] = Address{Name: "eda-transit", Kind: "ip-netmask", Value: "10.31.11.0/30"}
	snap.Addresses["red-host"] = Address{Name: "red-host", Kind: "ip-netmask", Value: "10.31.1.10/32"}
	snap.Rules = append(snap.Rules, Rule{ID: "w1", Name: "EDA-WATCH", Position: len(snap.Rules) + 1, From: []string{"inside"},
		To: []string{"inside"}, Source: []string{src}, Destination: []string{dst}, Service: []string{"any"},
		Action: "allow", Tags: tags})
	return snap
}

func steering(t *testing.T, rep Report) []SteerEntry {
	t.Helper()
	if rep.Derived == nil {
		t.Fatal("no derived translation")
	}
	return rep.Derived.Steering
}

func TestAWatchTaggedRuleSteersItsSubnetPair(t *testing.T) {
	rep := Evaluate(labConfig(), watchSnapshot(t, "eda-red", "eda-host2", SteerTag), steerEDA())
	rows := steering(t, rep)
	if len(rows) != 1 {
		t.Fatalf("steering %+v", rows)
	}
	r := rows[0]
	if r.State != Steered || r.Rule != "EDA-WATCH" || r.Router != "pan-inside-vrf" || r.NextHop != "10.31.11.2" || r.HopNode != "srl-leaf-1" {
		t.Fatalf("row %+v", r)
	}
	if r.Source != (SteerSide{Prefix: "10.31.1.0/24", VirtualNetwork: "pan-inside", Gateway: "irbinterface/pan-inside-gw"}) ||
		r.Destination != (SteerSide{Prefix: "10.31.13.0/30", VirtualNetwork: "pan-inside", Gateway: "routedinterface/pan-inside-host2"}) {
		t.Fatalf("sides %+v %+v", r.Source, r.Destination)
	}
	if rep.Summary.Steered != 1 {
		t.Fatalf("summary %+v", rep.Summary)
	}
}

func TestRemovingTheTagStopsSteeringAndChangesTheHash(t *testing.T) {
	on := Evaluate(labConfig(), watchSnapshot(t, "eda-red", "eda-host2", SteerTag), steerEDA())
	off := Evaluate(labConfig(), watchSnapshot(t, "eda-red", "eda-host2"), steerEDA())
	if len(steering(t, off)) != 0 || off.Summary.Steered != 0 {
		t.Fatalf("untagged rule steered: %+v", off.Derived.Steering)
	}
	if on.Derived.Hash == off.Derived.Hash {
		t.Fatal("steering does not change the derived hash")
	}
}

func TestSteeringRefusals(t *testing.T) {
	cases := []struct {
		name, src, dst, reason string
		edit                   func(*Snapshot, *EDAView)
	}{
		{"any", "any", "eda-host2", "ANY_SOURCE", nil},
		{"host", "red-host", "eda-host2", "NOT_A_FABRIC_SUBNET", nil},
		{"unresolved", "eda-red", "nothing", "UNRESOLVED_DESTINATION", nil},
		{"same subnet", "eda-red", "eda-red", "SAME_SUBNET", nil},
		{"other router", "eda-red", "eda-blue", "DIFFERENT_ROUTERS", nil},
		{"firewall link", "eda-red", "eda-transit", "FIREWALL_LINK", nil},
		{"no interface", "eda-red", "eda-host2", "NO_FIREWALL_INTERFACE", func(_ *Snapshot, v *EDAView) { v.Hops = nil }},
		{"disabled", "eda-red", "eda-host2", "RULE_DISABLED", func(s *Snapshot, _ *EDAView) { s.Rules[len(s.Rules)-1].Disabled = true }},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			snap, eda := watchSnapshot(t, c.src, c.dst, SteerTag), steerEDA()
			if c.edit != nil {
				c.edit(&snap, &eda)
			}
			rows := steering(t, Evaluate(labConfig(), snap, eda))
			if len(rows) != 1 || rows[0].State != Refused || !hasReason(rows[0].Reasons, c.reason) {
				t.Fatalf("want %s, got %+v", c.reason, rows)
			}
		})
	}
}
