package policy

import (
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
	eda := taggedEDA()
	delete(eda.TagTargets, "eda-green")
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if !reflect.DeepEqual(rep.Derived.Policy.VirtualNetworks, []string{"pan-inside", "pan-outside"}) || len(rep.Derived.Policy.Entries) != 2 {
		t.Fatalf("policy %+v", rep.Derived.Policy)
	}
	if green := rule(t, rep, "EDA-RED-to-GREEN-DENY"); !hasReason(green.Reasons, "GROUPTAG_NOT_ASSOCIATED") || green.DerivedEntries != 0 {
		t.Fatalf("RED to GREEN %+v", green)
	}
}

func TestDerivedGroupTagsTranslateOnceTheOperatorAssociatesThem(t *testing.T) {
	eda := taggedEDA()
	eda.GroupTags = map[string]bool{}
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if len(rep.Derived.Policy.Entries) != 3 || len(rep.Derived.GroupTags) != 5 {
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
	if !hasReason(group(t, rep, "eda-red").Reasons, "GROUPTAG_NOT_ASSOCIATED") ||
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
