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
		{"outside the fabric", "outside", "eda-host2", "NOT_IN_FABRIC_SUBNET", func(s *Snapshot, _ *EDAView) {
			s.Addresses["outside"] = Address{Name: "outside", Kind: "ip-netmask", Value: "192.0.2.1/32"}
		}},
		{"empty static group", "empty", "eda-host2", "EMPTY_SOURCE", func(s *Snapshot, _ *EDAView) {
			s.Groups["empty"] = AddressGroup{Name: "empty"}
		}},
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

// hybridSnapshot is the demo rulebase: RED may reach host2 on the web ports
// and nothing else (both exported), and EDA-WATCH-HOST2 steers the members of
// dynamic group eda-watched to host2 and denies the rest.
func hybridSnapshot(t *testing.T, members ...string) Snapshot {
	snap := alignedSnapshot(t)
	snap.Addresses["eda-host2-subnet"] = Address{Name: "eda-host2-subnet", Kind: "ip-netmask", Value: "10.31.13.0/30"}
	snap.Groups["eda-host2"] = AddressGroup{Name: "eda-host2", Static: []string{"eda-host2-subnet"}}
	watched := AddressGroup{Name: "eda-watched", Dynamic: true, Filter: "'eda-security-watch'"}
	for _, ip := range members {
		watched.Members = append(watched.Members, Member{Name: ip, Type: "registered-ip"})
	}
	snap.Groups["eda-watched"] = watched
	snap.Services["eda-web"] = Service{Name: "eda-web", Protocol: "tcp", Ports: "80,443"}
	rule := func(name, src, dst, svc, action string, tags ...string) Rule {
		return Rule{ID: name, Name: name, From: []string{"inside"}, To: []string{"inside"}, Source: []string{src},
			Destination: []string{dst}, Application: []string{"any"}, Service: []string{svc}, Action: action, Tags: tags}
	}
	snap.Rules = []Rule{
		rule("EDA-RED-to-HOST2-WEB", "eda-red", "eda-host2", "eda-web", "allow", ExportTag),
		rule("EDA-RED-to-HOST2-DENY", "eda-red", "eda-host2", "any", "deny", ExportTag),
		rule("EDA-WATCH-HOST2", "eda-watched", "eda-host2", "any", "deny", SteerTag),
		rule("allow-all", "any", "any", "any", "allow"),
	}
	for i := range snap.Rules {
		snap.Rules[i].Position = i + 1
	}
	return snap
}

func TestAWatchedIPIsSteeredAsAHost(t *testing.T) {
	rep := Evaluate(labConfig(), hybridSnapshot(t, "10.31.1.10"), steerEDA())
	rows := steering(t, rep)
	if len(rows) != 1 || rows[0].State != Steered || len(rows[0].Warnings) != 0 {
		t.Fatalf("steering %+v", rows)
	}
	r := rows[0]
	if r.Source != (SteerSide{Prefix: "10.31.1.10/32", Subnet: "10.31.1.0/24", VirtualNetwork: "pan-inside", Gateway: "irbinterface/pan-inside-gw"}) ||
		r.Destination != (SteerSide{Prefix: "10.31.13.0/30", VirtualNetwork: "pan-inside", Gateway: "routedinterface/pan-inside-host2"}) {
		t.Fatalf("sides %+v %+v", r.Source, r.Destination)
	}
	if r.Router != "pan-inside-vrf" || r.NextHop != "10.31.11.2" || rep.Summary.Steered != 1 {
		t.Fatalf("row %+v summary %+v", r, rep.Summary)
	}
}

func TestAStaticHostAddressIsSteeredAsAHost(t *testing.T) {
	rows := steering(t, Evaluate(labConfig(), watchSnapshot(t, "red-host", "eda-host2", SteerTag), steerEDA()))
	if len(rows) != 1 || rows[0].State != Steered || rows[0].Source.Prefix != "10.31.1.10/32" || rows[0].Source.Subnet != "10.31.1.0/24" {
		t.Fatalf("steering %+v", rows)
	}
}

func TestAnEmptyWatchGroupIsArmed(t *testing.T) {
	rep := Evaluate(labConfig(), hybridSnapshot(t), steerEDA())
	rows := steering(t, rep)
	if len(rows) != 1 || rows[0].State != Armed || !hasReason(rows[0].Reasons, "NO_MEMBERS") || rep.Summary.Steered != 0 {
		t.Fatalf("steering %+v summary %+v", rows, rep.Summary)
	}
}

func TestTaggingAnIPChangesTheHash(t *testing.T) {
	idle := Evaluate(labConfig(), hybridSnapshot(t), steerEDA())
	one := Evaluate(labConfig(), hybridSnapshot(t, "10.31.1.10"), steerEDA())
	two := Evaluate(labConfig(), hybridSnapshot(t, "10.31.1.10", "10.31.1.20"), steerEDA())
	if idle.Derived.Hash == one.Derived.Hash || one.Derived.Hash == two.Derived.Hash {
		t.Fatal("watch membership does not change the derived hash")
	}
	if two.Summary.Steered != 2 {
		t.Fatalf("summary %+v", two.Summary)
	}
}

func TestAWatchedIPInTheDestinationSubnetIsRefused(t *testing.T) {
	rows := steering(t, Evaluate(labConfig(), hybridSnapshot(t, "10.31.13.2"), steerEDA()))
	if len(rows) != 1 || rows[0].State != Refused || !hasReason(rows[0].Reasons, "SAME_SUBNET") {
		t.Fatalf("steering %+v", rows)
	}
}

func TestWatchWarnings(t *testing.T) {
	cases := []struct {
		name, warning string
		edit          func(*Snapshot)
	}{
		{"no deny", "WATCH_FALLTHROUGH_ALLOW", func(s *Snapshot) {
			s.Rules = append(s.Rules[:1], s.Rules[2:]...)
			s.Rules[1].Action = "allow"
		}},
		{"nothing after", "WATCH_NO_DENY", func(s *Snapshot) {
			s.Rules = []Rule{s.Rules[0], s.Rules[2]}
			s.Rules[1].Action, s.Rules[1].Service = "allow", []string{"eda-web"}
		}},
		{"allow not exported", "WATCH_ALLOW_NOT_IN_FABRIC", func(s *Snapshot) {
			s.Rules[0].Tags = nil
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			snap := hybridSnapshot(t, "10.31.1.10")
			c.edit(&snap)
			rows := steering(t, Evaluate(labConfig(), snap, steerEDA()))
			if len(rows) != 1 || rows[0].State != Steered || !hasReason(rows[0].Warnings, c.warning) {
				t.Fatalf("want %s, got %+v", c.warning, rows)
			}
		})
	}
}
