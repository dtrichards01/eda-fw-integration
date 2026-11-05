package policy

import (
	"net/netip"
	"reflect"
	"testing"
)

func TestDeriveTranslatesOverTheOperatorGroupTags(t *testing.T) {
	rep := Evaluate(labConfig(), alignedSnapshot(t), taggedEDA())
	d := rep.Derived
	want := []DerivedEntry{
		{Rule: "EDA-RED-to-BLUE-ALLOW", SourceGroupTag: "eda-red", DestinationGroupTag: "eda-blue", Protocol: "TCP", DestinationPortNumber: 80, Forward: "Accept"},
		{Rule: "EDA-RED-to-BLUE-ALLOW", SourceGroupTag: "eda-red", DestinationGroupTag: "eda-blue", Protocol: "TCP", DestinationPortNumber: 443, Forward: "Accept"},
		{Rule: "EDA-RED-to-GREEN-DENY", SourceGroupTag: "eda-red", DestinationGroupTag: "eda-green", Forward: "Drop"},
	}
	if len(d.Policy.Entries) != len(want) {
		t.Fatalf("entries %+v groups %+v", d.Policy.Entries, rep.Groups)
	}
	for i, e := range d.Policy.Entries {
		got := DerivedEntry{Rule: e.Rule, SourceGroupTag: e.SourceGroupTag, DestinationGroupTag: e.DestinationGroupTag,
			Protocol: e.Protocol, DestinationPortNumber: e.DestinationPortNumber, Forward: e.Forward}
		if got != want[i] || e.RuleID == "" || e.Bidirectional != (e.Forward == "Accept") {
			t.Fatalf("entry %d %+v", i, e)
		}
	}
	vnets := []string{"fg-inside", "pan-inside", "pan-outside"}
	if d.Policy.Name != "fw-palo-alto" || !reflect.DeepEqual(d.Policy.VirtualNetworks, vnets) || !reflect.DeepEqual(rep.VirtualNetworks, vnets) {
		t.Fatalf("policy %+v", d.Policy)
	}
	blue := rule(t, rep, "EDA-RED-to-BLUE-ALLOW")
	if blue.Classification != FabricEnforceable || blue.TranslationState != "VALIDATED" || blue.DerivedEntries != 2 {
		t.Fatalf("RED to BLUE %+v", blue)
	}
	secure := rule(t, rep, "EDA-RED-to-SECURE-ALLOW")
	if secure.DerivedEntries != 0 || !hasReason(secure.Reasons, "GROUP_NAME_NOT_LOWERCASE") || secure.Candidate != "" {
		t.Fatalf("EDA-RED and EDA-SECURE are upper case, so the rule is shown and rejected: %+v", secure)
	}
	for _, r := range rep.Rules {
		if r.BypassAuthorisation != "NOT_AUTHORISED" || r.PathState != "NOT_MANAGED" {
			t.Fatalf("%s derives no path: %+v", r.Name, r)
		}
	}
}

func TestPolicyCoversOnlyTheVirtualNetworksOfTheTagsItUses(t *testing.T) {
	snap := alignedSnapshot(t)
	for i, r := range snap.Rules {
		if r.Name == "EDA-RED-to-GREEN-DENY" {
			snap.Rules[i].Disabled = true
		}
	}
	rep := Evaluate(labConfig(), snap, taggedEDA())
	if !reflect.DeepEqual(rep.Derived.Policy.VirtualNetworks, []string{"pan-inside", "pan-outside"}) || len(rep.Derived.Policy.Entries) != 2 {
		t.Fatalf("policy %+v", rep.Derived.Policy)
	}
}

func TestAGroupNotAttachedYetTranslatesOverItsSubnetNetwork(t *testing.T) {
	eda := taggedEDA()
	delete(eda.TagTargets, "eda-green")
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	green := group(t, rep, "eda-green")
	if green.State != GroupNotAttached || !reflect.DeepEqual(green.VirtualNetworks, []string{"fg-inside"}) ||
		!hasReason(green.Reasons, "GROUPTAG_NOT_ASSOCIATED") {
		t.Fatalf("GREEN %+v", green)
	}
	if deny := rule(t, rep, "EDA-RED-to-GREEN-DENY"); deny.Classification != FabricEnforceableDeny || deny.DerivedEntries != 1 {
		t.Fatalf("RED to GREEN %+v", deny)
	}
	if vnets := []string{"fg-inside", "pan-inside", "pan-outside"}; !reflect.DeepEqual(rep.Derived.Policy.VirtualNetworks, vnets) {
		t.Fatalf("policy %+v", rep.Derived.Policy)
	}
}

// demoRules is what scripts/pan-demo-rules.py commits: four subnet rules and a
// last one whose destination group holds a /32.
func demoRules() (Snapshot, EDAView) {
	snap := Snapshot{PolicyRevision: "1", ObjectRevision: "1", Complete: true, RulesComplete: true,
		ReferencedObjectsComplete: true, EffectiveOrderComplete: true, MembershipReadComplete: true,
		Addresses: map[string]Address{}, Groups: map[string]AddressGroup{}, Tags: map[string]bool{ExportTag: true},
		Services: map[string]Service{"eda-tcp-web": {Name: "eda-tcp-web", Protocol: "tcp", Ports: "80,443"},
			"eda-tcp-ssh": {Name: "eda-tcp-ssh", Protocol: "tcp", Ports: "22"}}}
	eda := EDAView{VirtualNetworks: map[string]bool{"fw-pan-inside": true}, GroupTags: map[string]bool{}, GroupTagsReadable: true,
		TagTargets: map[string][]string{}, Attachments: map[string]Attachment{}}
	for _, g := range []struct{ group, prefix, vlan string }{
		{"eda-red", "10.31.1.0/24", "fw-pan-inside"}, {"eda-blue", "10.31.3.0/24", "fw-pan-blue"},
		{"eda-green", "10.31.4.0/24", "fw-pan-green"}, {"eda-red-1", "10.31.1.10/32", ""},
	} {
		snap.Addresses[g.group+"-ip"] = Address{Name: g.group + "-ip", Kind: "ip-netmask", Value: g.prefix}
		snap.Groups[g.group] = AddressGroup{Name: g.group, Static: []string{g.group + "-ip"}}
		if g.vlan != "" {
			eda.Subnets = append(eda.Subnets, Subnet{VirtualNetwork: "fw-pan-inside", BridgeDomain: g.vlan, Prefix: netip.MustParsePrefix(g.prefix)})
			eda.Attachments["vlan/"+g.vlan] = Attachment{VirtualNetwork: "fw-pan-inside", BridgeDomain: g.vlan}
		}
	}
	for i, r := range [][5]string{
		{"EDA-RED-to-BLUE-WEB", "eda-red", "eda-blue", "eda-tcp-web", "allow"},
		{"EDA-RED-to-BLUE-SSH", "eda-red", "eda-blue", "eda-tcp-ssh", "deny"},
		{"EDA-BLUE-to-GREEN-WEB", "eda-blue", "eda-green", "eda-tcp-web", "allow"},
		{"EDA-RED-to-GREEN-DENY", "eda-red", "eda-green", "any", "deny"},
		{"EDA-BLUE-to-RED1-SSH", "eda-blue", "eda-red-1", "eda-tcp-ssh", "allow"},
	} {
		snap.Rules = append(snap.Rules, Rule{ID: r[0], Name: r[0], Position: i + 1, From: []string{"inside"}, To: []string{"inside"},
			Source: []string{r[1]}, Destination: []string{r[2]}, SourceUser: []string{"any"}, Category: []string{"any"},
			Application: []string{"any"}, Service: []string{r[3]}, Tags: []string{ExportTag}, Action: r[4]})
	}
	return snap, eda
}

func TestTheDemoRulesDeriveBeforeAssociationAndRejectTheHostRule(t *testing.T) {
	snap, eda := demoRules()
	rep := Evaluate(labConfig(), snap, eda)
	if rep.Summary.Exported != 5 || rep.Summary.Eligible != 4 || len(rep.Derived.Policy.Entries) != 6 ||
		!reflect.DeepEqual(rep.Derived.Policy.VirtualNetworks, []string{"fw-pan-inside"}) {
		t.Fatalf("summary %+v policy %+v", rep.Summary, rep.Derived.Policy)
	}
	for _, name := range []string{"eda-red", "eda-blue", "eda-green"} {
		if g := group(t, rep, name); g.State != GroupNotAttached {
			t.Fatalf("%s %+v", name, g)
		}
	}
	if g := group(t, rep, "eda-red-1"); g.State != GroupUnresolved || !hasReason(g.Reasons, "HOST_MEMBER_NOT_SUPPORTED") {
		t.Fatalf("red-1 %+v", g)
	}
	bad := rule(t, rep, "EDA-BLUE-to-RED1-SSH")
	if bad.Classification != Unsupported || !hasReason(bad.Reasons, "IDENTITY_UNRESOLVED") || bad.DerivedEntries != 0 {
		t.Fatalf("bad rule %+v", bad)
	}
	for tag, vlan := range map[string]string{"eda-red": "fw-pan-inside", "eda-blue": "fw-pan-blue", "eda-green": "fw-pan-green"} {
		eda.GroupTags[tag] = true
		eda.TagTargets[tag] = []string{"vlan/" + vlan}
	}
	attached := Evaluate(labConfig(), snap, eda)
	if len(attached.Derived.Policy.Entries) != 6 || group(t, attached, "eda-red").State != GroupResolved {
		t.Fatalf("attached %+v", attached.Derived.Policy)
	}
}

// TestTheDemoRulesDeriveAndTheHostRuleIsRejected is the policy
// scripts/pan-demo-rules.py commits, before any AssociationPolicy exists.
func TestTheDemoRulesDeriveAndTheHostRuleIsRejected(t *testing.T) {
	eda := EDAView{VirtualNetworks: map[string]bool{"fw-pan-inside": true}, GroupTags: map[string]bool{}, GroupTagsReadable: true,
		TagTargets: map[string][]string{}, Attachments: map[string]Attachment{}}
	for name, prefix := range map[string]string{"fw-pan-inside": "10.31.1.0/24", "fw-pan-blue": "10.31.3.0/24", "fw-pan-green": "10.31.4.0/24"} {
		eda.Subnets = append(eda.Subnets, Subnet{VirtualNetwork: "fw-pan-inside", BridgeDomain: name, Prefix: netip.MustParsePrefix(prefix)})
		eda.Attachments["vlan/"+name] = Attachment{VirtualNetwork: "fw-pan-inside", BridgeDomain: name}
	}
	snap := alignedSnapshot(t)
	for name, value := range map[string]string{"eda-red-subnet": "10.31.1.0/24", "eda-blue-subnet": "10.31.3.0/24",
		"eda-green-subnet": "10.31.4.0/24", "eda-red-1-ip": "10.31.1.10/32"} {
		snap.Addresses[name] = Address{Name: name, Kind: "ip-netmask", Value: value}
	}
	snap.Groups["eda-red-1"] = AddressGroup{Name: "eda-red-1", Static: []string{"eda-red-1-ip"}}
	snap.Services["eda-tcp-web"] = Service{Name: "eda-tcp-web", Protocol: "tcp", Ports: "80,443"}
	snap.Services["eda-tcp-ssh"] = Service{Name: "eda-tcp-ssh", Protocol: "tcp", Ports: "22"}
	mk := func(name, src, dst, svc, action string, tags ...string) Rule {
		return Rule{ID: name, Name: name, From: []string{"inside"}, To: []string{"inside"}, Source: []string{src},
			Destination: []string{dst}, Application: []string{"any"}, Service: []string{svc}, Action: action, Tags: tags}
	}
	snap.Rules = []Rule{
		mk("EDA-RED-to-BLUE-WEB", "eda-red", "eda-blue", "eda-tcp-web", "allow", ExportTag),
		mk("EDA-RED-to-BLUE-SSH", "eda-red", "eda-blue", "eda-tcp-ssh", "deny", ExportTag),
		mk("EDA-BLUE-to-GREEN-WEB", "eda-blue", "eda-green", "eda-tcp-web", "allow", ExportTag),
		mk("EDA-RED-to-GREEN-DENY", "eda-red", "eda-green", "any", "deny", ExportTag),
		mk("EDA-BLUE-to-RED1-SSH", "eda-blue", "eda-red-1", "eda-tcp-ssh", "allow", ExportTag),
		mk("lab-untagged", "any", "any", "any", "allow"),
	}
	for i := range snap.Rules {
		snap.Rules[i].Position = i + 1
	}
	rep := Evaluate(labConfig(), snap, eda)
	if rep.Summary.Exported != 5 || rep.Summary.Eligible != 4 || len(rep.Derived.Policy.Entries) != 6 ||
		!reflect.DeepEqual(rep.Derived.Policy.VirtualNetworks, []string{"fw-pan-inside"}) {
		t.Fatalf("summary %+v policy %+v", rep.Summary, rep.Derived.Policy)
	}
	bad := rule(t, rep, "EDA-BLUE-to-RED1-SSH")
	if bad.Classification != Unsupported || !hasReason(bad.Reasons, "IDENTITY_UNRESOLVED") {
		t.Fatalf("host rule %+v", bad)
	}
	if g := group(t, rep, "eda-red-1"); g.State != GroupUnresolved || !hasReason(g.Reasons, "HOST_MEMBER_NOT_SUPPORTED") {
		t.Fatalf("host group %+v", g)
	}
	var tags []string
	for _, g := range rep.Derived.GroupTags {
		tags = append(tags, g.Name)
	}
	if !reflect.DeepEqual(tags, []string{"eda-red", "eda-blue", "eda-green"}) {
		t.Fatalf("the rejected rule's group eda-red-1 is not derived: %v", tags)
	}
	for _, name := range []string{"eda-red", "eda-blue", "eda-green"} {
		if g := group(t, rep, name); g.State != GroupNotAttached {
			t.Fatalf("%s %+v", name, g)
		}
	}
}

func TestANotAttachedGroupStillNeedsFabricSubnets(t *testing.T) {
	snap := alignedSnapshot(t)
	setAddress(snap, "eda-green-subnet", "10.99.0.0/24")
	rep := Evaluate(labConfig(), snap, labEDA())
	if green := group(t, rep, "eda-green"); green.State != GroupUnresolved || !hasReason(green.Reasons, "UNMANAGED_MEMBER") {
		t.Fatalf("a member outside every fabric subnet blocks the group: %+v", green)
	}
	if deny := rule(t, rep, "EDA-RED-to-GREEN-DENY"); deny.DerivedEntries != 0 {
		t.Fatalf("RED to GREEN %+v", deny)
	}
	snap = alignedSnapshot(t)
	setAddress(snap, "eda-green-subnet", "10.31.1.0/24")
	rep = Evaluate(labConfig(), snap, labEDA())
	if green := group(t, rep, "eda-green"); green.State != GroupUnresolved || !hasReason(green.Reasons, "OVERLAPPING_MEMBERSHIP") {
		t.Fatalf("overlapping groups block each other before they are attached too: %+v", green)
	}
}

func TestDerivedGroupTagsTranslateOnceTheOperatorAssociatesThem(t *testing.T) {
	eda := taggedEDA()
	eda.GroupTags = map[string]bool{}
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if len(rep.Derived.Policy.Entries) != 3 || len(rep.Derived.GroupTags) != 3 {
		t.Fatalf("tags %+v entries %+v", rep.Derived.GroupTags, rep.Derived.Policy.Entries)
	}
	if red := group(t, rep, "eda-red"); red.State != GroupResolved || red.TagSource != TagDerived {
		t.Fatalf("RED %+v", red)
	}
}

func TestDynamicGroupsResolveLikeStaticOnes(t *testing.T) {
	snap := alignedSnapshot(t)
	snap.Groups["eda-red"] = AddressGroup{Name: "eda-red", Dynamic: true, Filter: "'eda-colour-red'",
		Members: []Member{{Name: "eda-red-subnet", Type: "address-object"}}}
	rep := Evaluate(labConfig(), snap, taggedEDA())
	if g := group(t, rep, "eda-red"); g.State != GroupResolved || !g.Dynamic {
		t.Fatalf("dynamic RED %+v", g)
	}
	if len(rep.Derived.Policy.Entries) != 3 {
		t.Fatalf("entries %+v", rep.Derived.Policy.Entries)
	}
}

func TestDeriveBlocksOnRoutersWithoutEVPN(t *testing.T) {
	eda := taggedEDA()
	eda.Routers = map[string][]Router{"pan-inside": {{Name: "pan-inside-vrf", Type: "Simple"}}, "pan-outside": {{Name: "r2", Type: RouterTypeEVPN}}}
	clean := Evaluate(labConfig(), alignedSnapshot(t), taggedEDA())
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if !reflect.DeepEqual(rep.Derived.Blockers, []string{"ROUTER_NOT_EVPN: pan-inside/pan-inside-vrf is Simple"}) {
		t.Fatalf("blockers %q", rep.Derived.Blockers)
	}
	if rep.Derived.Hash != clean.Derived.Hash || len(rep.Derived.Policy.Entries) != 3 {
		t.Fatal("a blocker does not change the translation")
	}
}

func TestDeriveIsDeterministic(t *testing.T) {
	a := Evaluate(labConfig(), alignedSnapshot(t), taggedEDA())
	b := Evaluate(labConfig(), alignedSnapshot(t), taggedEDA())
	if a.Derived.Hash == "" || a.Derived.Hash != b.Derived.Hash || !reflect.DeepEqual(a.Derived, b.Derived) {
		t.Fatalf("hash %q vs %q", a.Derived.Hash, b.Derived.Hash)
	}
}

func TestAMemberOutsideItsTagTargetsBlocksTheGroup(t *testing.T) {
	eda := taggedEDA()
	eda.TagTargets["eda-red"] = []string{"vlan/pan-outside"}
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	red := group(t, rep, "eda-red")
	blue := group(t, rep, "eda-blue")
	if !hasReason(red.Reasons, "MEMBER_OUTSIDE_TAG_TARGETS") || red.Members[0].State != MemberCrossScope ||
		!hasReason(red.Reasons, "TARGET_SHARED") || !hasReason(blue.Reasons, "TARGET_SHARED") ||
		!hasReason(blue.Reasons, "SUBNET_SPLIT_ACROSS_TAGS: eda-blue-subnet vlan/pan-outside is also eda-red") {
		t.Fatalf("RED %+v BLUE %+v", red, blue)
	}
	if len(rep.Derived.Policy.Entries) != 0 {
		t.Fatalf("nothing derives from an unresolved identity: %+v", rep.Derived)
	}
}

func TestGroupTagsNeedAssociationsThatResolve(t *testing.T) {
	eda := taggedEDA()
	delete(eda.TagTargets, "eda-red")
	eda.TagTargets["eda-blue"] = []string{"vlan/nope"}
	delete(eda.TagTargets, "eda-green")
	eda.TagSelectors = map[string]bool{"eda-green": true}
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if red := group(t, rep, "eda-red"); red.State != GroupNotAttached || !hasReason(red.Reasons, "GROUPTAG_NOT_ASSOCIATED") ||
		!hasReason(group(t, rep, "eda-blue").Reasons, "TARGET_NOT_FOUND") ||
		!hasReason(group(t, rep, "eda-green").Reasons, "ASSOCIATION_SELECTOR_NOT_EXPANDED") {
		t.Fatalf("groups %+v", rep.Groups)
	}
	if len(rep.Derived.Policy.Entries) != 0 {
		t.Fatalf("entries %+v", rep.Derived.Policy.Entries)
	}
}

func TestExportMarkerFollowsTheVendor(t *testing.T) {
	pan := Rule{Tags: []string{ExportTag}, Section: "other"}
	fg := Rule{Section: ExportTag}
	if !exported(MarkerRuleTag, pan) || exported(MarkerRuleTag, fg) {
		t.Fatal("Palo Alto exports by rule tag only")
	}
	if !exported(MarkerSectionLabel, fg) || exported(MarkerSectionLabel, pan) {
		t.Fatal("FortiGate exports by section label only")
	}
	if actionClass("accept") != "allow" || actionClass("deny") != "deny" {
		t.Fatal("FortiGate actions map to allow and deny")
	}
	if p := (Config{}).Profile(); p.Vendor != "paloalto" || !p.Reader {
		t.Fatalf("empty vendor is Palo Alto: %+v", p)
	}
	if p := (Config{Vendor: "checkpoint"}).Profile(); p.ManagementMode != "" || p.Reader {
		t.Fatalf("unknown vendor has no profile: %+v", p)
	}
	if (Config{Vendor: "fortinet"}).ManagementScope() != "root" || (Config{Scope: "vsys2"}).ManagementScope() != "vsys2" {
		t.Fatal("scope defaults per vendor")
	}
}

func TestPortParts(t *testing.T) {
	cases := map[string]struct {
		n  int
		r  string
		ok bool
	}{
		"80": {80, "", true}, " 443 ": {443, "", true}, "8000-8100": {0, "8000-8100", true},
		"22-22": {22, "", true}, "90-80": {0, "", false}, "x": {0, "", false}, "70000": {0, "", false},
		"0": {0, "", false}, "0-10": {0, "", false},
	}
	for in, want := range cases {
		n, r, ok := port(in)
		if n != want.n || r != want.r || ok != want.ok {
			t.Fatalf("%q: %d %q %v", in, n, r, ok)
		}
	}
}

func TestEntriesExpandProtocolsAndSourcePorts(t *testing.T) {
	ev := evaluator{snap: Snapshot{Services: map[string]Service{
		"s": {Name: "s", Protocol: "udp", Ports: "53,5000-5010", SourcePorts: "1024-65535"},
	}}}
	got, ok := ev.entries(Rule{Name: "r", ID: "id", Action: "allow", Service: []string{"s"}}, "a", "b")
	if !ok || len(got) != 2 || got[0].Protocol != "UDP" || got[0].DestinationPortNumber != 53 ||
		got[1].DestinationPortRange != "5000-5010" || got[1].SourcePortRange != "1024-65535" {
		t.Fatalf("entries %+v", got)
	}
}
