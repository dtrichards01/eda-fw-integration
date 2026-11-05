package policy

import (
	"encoding/json"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

// The testdata/pan files are the lab Palo Alto (PAN-OS 11.2.3, vsys1) at
// config version 19, captured by scripts/fw-pan-policy-capture.sh.
var panFiles = map[string]string{
	"rules": "rules.xml", "tags": "tags.xml", "address": "address.xml", "address-group": "address-group.xml",
	"service": "service.xml", "service-group": "service-group.xml", "shared": "shared.xml",
	"dag-runtime": "dag-runtime.xml", "registered-ip": "registered-ip.xml",
}

func labSections(t *testing.T) map[string]string {
	t.Helper()
	out := map[string]string{}
	for name, file := range panFiles {
		raw, err := os.ReadFile(filepath.Join("testdata", "pan", file))
		if err != nil {
			t.Fatal(err)
		}
		out[name] = string(raw)
	}
	return out
}

func labSnapshot(t *testing.T) Snapshot {
	return NormalisePAN("vsys1", "19", "19", labSections(t), nil)
}

// alignedSnapshot is the capture with the lab Palo Alto aligned to the
// fabric: static groups eda-red, eda-blue and eda-green, each holding the
// /24 of its zone, used by the RED to BLUE and RED to GREEN rules. RED to
// SECURE still names the captured upper-case groups.
func alignedSnapshot(t *testing.T) Snapshot {
	snap := labSnapshot(t)
	for group, prefix := range map[string]string{"eda-red": "10.31.1.0/24", "eda-blue": "10.31.2.0/24", "eda-green": "10.21.1.0/24"} {
		obj := group + "-subnet"
		snap.Addresses[obj] = Address{Name: obj, Kind: "ip-netmask", Value: prefix}
		snap.Groups[group] = AddressGroup{Name: group, Static: []string{obj}}
	}
	rename := map[string]string{"EDA-RED": "eda-red", "EDA-BLUE": "eda-blue", "EDA-GREEN": "eda-green"}
	for i := range snap.Rules {
		if snap.Rules[i].Name == "EDA-RED-to-SECURE-ALLOW" {
			continue
		}
		for j, s := range snap.Rules[i].Source {
			if n, ok := rename[s]; ok {
				snap.Rules[i].Source[j] = n
			}
		}
		for j, d := range snap.Rules[i].Destination {
			if n, ok := rename[d]; ok {
				snap.Rules[i].Destination[j] = n
			}
		}
	}
	return snap
}

func setAddress(snap Snapshot, name, value string) {
	a := snap.Addresses[name]
	a.Value = value
	snap.Addresses[name] = a
}

func labConfig() Config {
	return Config{Firewall: "palo-alto", Vendor: "paloalto"}
}

// labEDA is clab-pan-d3l with no GroupTags: four client VNETs, each with a
// VLAN and bridge domain of the same name.
func labEDA() EDAView {
	v := EDAView{VirtualNetworks: map[string]bool{}, GroupTags: map[string]bool{}, GroupTagsReadable: true,
		TagTargets: map[string][]string{}, Attachments: map[string]Attachment{}}
	for name, prefix := range map[string]string{
		"pan-inside": "10.31.1.0/24", "pan-outside": "10.31.2.0/24", "fg-inside": "10.21.1.0/24", "fg-outside": "10.21.2.0/24",
	} {
		v.VirtualNetworks[name] = true
		v.Subnets = append(v.Subnets, Subnet{VirtualNetwork: name, BridgeDomain: name, Prefix: netip.MustParsePrefix(prefix)})
		v.Attachments["vlan/"+name] = Attachment{VirtualNetwork: name, BridgeDomain: name}
	}
	return v
}

// taggedEDA adds the operator's Microsegmentation App objects: GroupTags
// eda-red, eda-blue and eda-green, each associated with the VLAN its
// firewall members sit in. There is no eda-secure.
func taggedEDA() EDAView {
	v := labEDA()
	for tag, vlan := range map[string]string{"eda-red": "pan-inside", "eda-blue": "pan-outside", "eda-green": "fg-inside"} {
		v.GroupTags[tag] = true
		v.TagTargets[tag] = []string{"vlan/" + vlan}
	}
	return v
}

func rule(t *testing.T, rep Report, name string) RuleResult {
	t.Helper()
	for _, r := range rep.Rules {
		if r.Name == name {
			return r
		}
	}
	t.Fatalf("rule %s not in report", name)
	return RuleResult{}
}

func group(t *testing.T, rep Report, name string) GroupResult {
	t.Helper()
	for _, g := range rep.Groups {
		if g.AddressGroup == name {
			return g
		}
	}
	t.Fatalf("group %s not in report", name)
	return GroupResult{}
}

func hasReason(reasons []string, want string) bool {
	for _, r := range reasons {
		if r == want || strings.HasPrefix(r, want+":") {
			return true
		}
	}
	return false
}

func TestLabSnapshotIsCompleteAndOrdered(t *testing.T) {
	snap := labSnapshot(t)
	if !snap.Complete || snap.PolicyRevision != "19" || len(snap.Problems) != 0 {
		t.Fatalf("complete=%v revision=%q problems=%v", snap.Complete, snap.PolicyRevision, snap.Problems)
	}
	var names []string
	for _, r := range snap.Rules {
		names = append(names, r.Name)
	}
	want := []string{"EDA-RED-to-BLUE-ALLOW", "EDA-RED-to-SECURE-ALLOW", "EDA-RED-to-GREEN-DENY", "eda-icmp-c1-c2",
		"eda-deny-ssh-c1-c2", "eda-web-l4", "eda-appid-web", "eda-disabled", "eda-negated-src", "lab-untagged", "allow-all"}
	if !reflect.DeepEqual(names, want) {
		t.Fatalf("order %v", names)
	}
	if snap.Rules[0].ID != "336d03a4-c780-474f-a9af-ffee6193b338" {
		t.Fatalf("rule id is the uuid, got %q", snap.Rules[0].ID)
	}
	if got := snap.Groups["EDA-SECURE"].Members; len(got) != 1 || got[0].Name != "eda-secure-prefix" {
		t.Fatalf("EDA-SECURE members %v", got)
	}
	if got := snap.Registered["10.31.2.10"]; !reflect.DeepEqual(got, []string{"web"}) {
		t.Fatalf("registered %v", got)
	}
}

func TestWithoutAssociationsThePolicyDerivesOverTheSubnetNetworks(t *testing.T) {
	rep := Evaluate(labConfig(), alignedSnapshot(t), labEDA())
	if rep.SourceHealth != SourceOK || rep.Summary.Rules != 11 || rep.Summary.Exported != 9 {
		t.Fatalf("health %s summary %+v", rep.SourceHealth, rep.Summary)
	}
	if rep.Summary.FabricEnforceable != 1 || rep.Summary.FabricEnforceableDeny != 1 || len(rep.Derived.Policy.Entries) != 3 {
		t.Fatalf("RED to BLUE and RED to GREEN translate before any GroupTag is associated: %+v", rep.Summary)
	}
	if vnets := []string{"fg-inside", "pan-inside", "pan-outside"}; !reflect.DeepEqual(rep.Derived.Policy.VirtualNetworks, vnets) {
		t.Fatalf("scoped to the networks of the group subnets: %v", rep.Derived.Policy.VirtualNetworks)
	}
	var tags []string
	for _, g := range rep.Derived.GroupTags {
		tags = append(tags, g.Name+"="+g.AddressGroup)
	}
	want := []string{"eda-red=eda-red", "eda-blue=eda-blue", "eda-green=eda-green"}
	if !reflect.DeepEqual(tags, want) {
		t.Fatalf("only the groups a translated rule uses become GroupTags, not web-servers or dag-web: %v", tags)
	}
	for _, r := range rep.Rules {
		if r.PathState != "NOT_MANAGED" || r.BypassAuthorisation != "NOT_AUTHORISED" {
			t.Fatalf("%s path %s bypass %s", r.Name, r.PathState, r.BypassAuthorisation)
		}
		if r.Name == "lab-untagged" || r.Name == "allow-all" {
			t.Fatalf("untagged rule %s exported", r.Name)
		}
	}
	blue := rule(t, rep, "EDA-RED-to-BLUE-ALLOW")
	if blue.Classification != FabricEnforceable || blue.TranslationState != "VALIDATED" || blue.DerivedEntries != 2 {
		t.Fatalf("RED to BLUE %+v", blue)
	}
	if !reflect.DeepEqual(blue.Requires, []string{"action.allow", "ipv4", "tcp.destinationPort"}) {
		t.Fatalf("RED to BLUE requires %v", blue.Requires)
	}
	if green := rule(t, rep, "EDA-RED-to-GREEN-DENY"); green.Candidate != FabricEnforceableDeny {
		t.Fatalf("RED to GREEN %+v", green)
	}
	icmp := rule(t, rep, "eda-icmp-c1-c2")
	if icmp.Candidate != "" || !hasReason(icmp.Reasons, "UNCONTROLLED_IDENTITY") || !hasReason(icmp.Reasons, "APP_ID") {
		t.Fatalf("icmp %+v", icmp)
	}
	if r := rule(t, rep, "eda-disabled"); r.Enabled || r.Eligible || !reflect.DeepEqual(r.Reasons, []string{"RULE_DISABLED"}) {
		t.Fatalf("disabled %+v", r)
	}
	if r := rule(t, rep, "eda-negated-src"); !hasReason(r.Reasons, "NEGATED_SOURCE") {
		t.Fatalf("negated %+v", r)
	}
	if r := rule(t, rep, "eda-appid-web"); !hasReason(r.Reasons, "UNCONTROLLED_IDENTITY") {
		t.Fatalf("client1 is an address object, not a group: %+v", r)
	}
	if r := rule(t, rep, "eda-deny-ssh-c1-c2"); !hasReason(r.Reasons, "PRECEDENCE_AMBIGUOUS") {
		t.Fatalf("an earlier allow may match the same SSH traffic: %+v", r)
	}
}

func TestGroupsMapToGroupTagsOfTheSameName(t *testing.T) {
	rep := Evaluate(labConfig(), alignedSnapshot(t), labEDA())
	red := group(t, rep, "eda-red")
	if red.State != GroupNotAttached || red.GroupTag != "eda-red" || red.TagSource != TagDerived ||
		!reflect.DeepEqual(red.Reasons, []string{"GROUPTAG_NOT_ASSOCIATED: eda-red"}) ||
		!reflect.DeepEqual(red.VirtualNetworks, []string{"pan-inside"}) {
		t.Fatalf("RED %+v", red)
	}
	rep = Evaluate(labConfig(), alignedSnapshot(t), taggedEDA())
	red = group(t, rep, "eda-red")
	if red.State != GroupResolved || red.TagSource != TagOperator || red.Members[0].State != MemberInScope ||
		red.Members[0].Address != "10.31.1.0/24" || !reflect.DeepEqual(red.VirtualNetworks, []string{"pan-inside"}) {
		t.Fatalf("RED %+v", red)
	}
	if blue := group(t, rep, "eda-blue"); blue.State != GroupResolved {
		t.Fatalf("BLUE %+v", blue)
	}
}

func TestUpperCaseGroupNamesRejectTheRule(t *testing.T) {
	rep := Evaluate(labConfig(), labSnapshot(t), taggedEDA())
	red := group(t, rep, "EDA-RED")
	if red.State != GroupNoTag || red.TagSource != "" || !hasReason(red.Reasons, "GROUP_NAME_NOT_LOWERCASE: EDA-RED") {
		t.Fatalf("an upper-case name is not lowercased into a GroupTag: %+v", red)
	}
	for _, name := range []string{"EDA-RED-to-BLUE-ALLOW", "EDA-RED-to-SECURE-ALLOW", "EDA-RED-to-GREEN-DENY"} {
		r := rule(t, rep, name)
		if r.Classification != Unsupported || r.Candidate != "" || r.Eligible || r.DerivedEntries != 0 ||
			!hasReason(r.Reasons, "GROUP_NAME_NOT_LOWERCASE") {
			t.Fatalf("%s %+v", name, r)
		}
	}
	for _, d := range rep.Derived.GroupTags {
		if d.AddressGroup != strings.ToLower(d.AddressGroup) {
			t.Fatalf("derived %+v", d)
		}
	}
	if len(rep.Derived.Policy.Entries) != 0 {
		t.Fatalf("entries %+v", rep.Derived.Policy.Entries)
	}
	secure := rule(t, Evaluate(labConfig(), alignedSnapshot(t), taggedEDA()), "EDA-RED-to-SECURE-ALLOW")
	if !hasReason(secure.Reasons, "GROUP_NAME_NOT_LOWERCASE") || secure.Candidate != "" {
		t.Fatalf("one upper-case side rejects the rule: %+v", secure)
	}
}

func TestHostMembersAreRejected(t *testing.T) {
	snap := alignedSnapshot(t)
	setAddress(snap, "eda-red-subnet", "10.31.1.10/32")
	rep := Evaluate(labConfig(), snap, taggedEDA())
	red := group(t, rep, "eda-red")
	if red.State != GroupUnresolved || red.Members[0].State != MemberHost || !hasReason(red.Reasons, "HOST_MEMBER_NOT_SUPPORTED: eda-red-subnet") {
		t.Fatalf("the fabric tags the VLAN, not 10.31.1.10: %+v", red)
	}
	if r := rule(t, rep, "EDA-RED-to-BLUE-ALLOW"); r.DerivedEntries != 0 || !hasReason(r.Reasons, "IDENTITY_UNRESOLVED") {
		t.Fatalf("RED to BLUE %+v", r)
	}
	dag := Evaluate(labConfig(), alignedSnapshot(t), taggedEDA())
	if g := group(t, dag, "dag-web"); g.Members[0].Type != "registered-ip" || g.Members[0].State != MemberHost {
		t.Fatalf("a registered IP is a host too: %+v", g)
	}
}

func TestAMemberMustEqualAnAttachmentSubnet(t *testing.T) {
	for value, want := range map[string]string{
		"10.31.1.0/25": "SUBNET_NOT_ATTACHMENT", "10.31.0.0/16": "SUBNET_NOT_ATTACHMENT", "10.99.0.0/24": "UNMANAGED_MEMBER",
	} {
		snap := alignedSnapshot(t)
		setAddress(snap, "eda-red-subnet", value)
		rep := Evaluate(labConfig(), snap, taggedEDA())
		if red := group(t, rep, "eda-red"); red.State != GroupUnresolved || !hasReason(red.Reasons, want) {
			t.Fatalf("%s: %+v", value, red)
		}
		if len(rep.Derived.Policy.Entries) != 0 {
			t.Fatalf("%s: both rules use RED: %+v", value, rep.Derived.Policy.Entries)
		}
	}
}

func TestASubnetSplitAcrossTagsBlocksTheGroup(t *testing.T) {
	eda := taggedEDA()
	eda.Attachments["vlan/pan-inside-2"] = Attachment{VirtualNetwork: "pan-inside", BridgeDomain: "pan-inside"}
	red := group(t, Evaluate(labConfig(), alignedSnapshot(t), eda), "eda-red")
	if red.State != GroupUnresolved || red.Members[0].State != MemberSplit ||
		!hasReason(red.Reasons, "SUBNET_SPLIT_ACROSS_TAGS: eda-red-subnet vlan/pan-inside-2 is not eda-red") {
		t.Fatalf("an untagged VLAN in the bridge domain leaves hosts of the /24 untagged: %+v", red)
	}
	eda.TagTargets["eda-red"] = append(eda.TagTargets["eda-red"], "vlan/pan-inside-2")
	if red := group(t, Evaluate(labConfig(), alignedSnapshot(t), eda), "eda-red"); red.State != GroupResolved {
		t.Fatalf("every VLAN of the bridge domain tagged: %+v", red)
	}
	eda.GroupTags["eda-other"] = true
	eda.TagTargets["eda-other"] = []string{"vlan/pan-inside-2"}
	red = group(t, Evaluate(labConfig(), alignedSnapshot(t), eda), "eda-red")
	if !hasReason(red.Reasons, "SUBNET_SPLIT_ACROSS_TAGS: eda-red-subnet vlan/pan-inside-2 is also eda-other") {
		t.Fatalf("a VLAN that also carries another GroupTag: %+v", red)
	}
}

func TestARoutedInterfaceSubnetIsAnAttachment(t *testing.T) {
	eda := taggedEDA()
	eda.Subnets = append(eda.Subnets, Subnet{VirtualNetwork: "pan-inside", Attachment: "routedinterface/pan-inside-transit",
		Prefix: netip.MustParsePrefix("10.31.11.0/30")})
	eda.Attachments["routedinterface/pan-inside-transit"] = Attachment{VirtualNetwork: "pan-inside"}
	eda.TagTargets["eda-red"] = []string{"routedinterface/pan-inside-transit"}
	snap := alignedSnapshot(t)
	setAddress(snap, "eda-red-subnet", "10.31.11.0/30")
	rep := Evaluate(labConfig(), snap, eda)
	if red := group(t, rep, "eda-red"); red.State != GroupResolved || !reflect.DeepEqual(red.VirtualNetworks, []string{"pan-inside"}) {
		t.Fatalf("RED %+v", red)
	}
	if len(rep.Derived.Policy.Entries) != 3 {
		t.Fatalf("entries %+v", rep.Derived.Policy.Entries)
	}
}

func derivedNames(rep Report) []string {
	var tags []string
	for _, g := range rep.Derived.GroupTags {
		tags = append(tags, g.Name)
	}
	return tags
}

func TestOperatorGroupTagsAreUsedAndOnlyTheRestDerive(t *testing.T) {
	eda := taggedEDA()
	delete(eda.GroupTags, "eda-green")
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if tags := derivedNames(rep); !reflect.DeepEqual(tags, []string{"eda-green"}) {
		t.Fatalf("derived %v", tags)
	}
	if g := group(t, rep, "eda-red"); g.TagSource != TagOperator {
		t.Fatalf("RED %+v", g)
	}
	delete(eda.TagTargets, "eda-green")
	if tags := derivedNames(Evaluate(labConfig(), alignedSnapshot(t), eda)); !reflect.DeepEqual(tags, []string{"eda-green"}) {
		t.Fatalf("an association does not change who makes the tag: %v", tags)
	}
}

func TestOnlyGroupsATranslatedRuleUsesDerive(t *testing.T) {
	rep := Evaluate(labConfig(), alignedSnapshot(t), labEDA())
	for _, name := range []string{"web-servers", "dag-web"} {
		if g := group(t, rep, name); g.TagSource != TagDerived || g.State != GroupUnresolved {
			t.Fatalf("%s is still shown: %+v", name, g)
		}
	}
	if tags := derivedNames(rep); !reflect.DeepEqual(tags, []string{"eda-red", "eda-blue", "eda-green"}) {
		t.Fatalf("a group only rejected rules use is not derived: %v", tags)
	}
	snap := alignedSnapshot(t)
	setAddress(snap, "eda-green-subnet", "10.99.0.0/24")
	if tags := derivedNames(Evaluate(labConfig(), snap, labEDA())); !reflect.DeepEqual(tags, []string{"eda-red", "eda-blue"}) {
		t.Fatalf("GREEN's only rule no longer translates: %v", tags)
	}
}

func TestAGroupTagAnotherFirewallDerivesIsUsedNotDerived(t *testing.T) {
	eda := labEDA()
	eda.ClaimedTags = map[string]string{"eda-red": "fortigate", "eda-blue": "palo-alto"}
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if s := group(t, rep, "eda-red"); s.TagSource != TagClaimedBy+"fortigate" {
		t.Fatalf("eda-red %+v", s)
	}
	if tags := derivedNames(rep); !reflect.DeepEqual(tags, []string{"eda-blue", "eda-green"}) {
		t.Fatalf("a firewall's own claim still derives: %v", tags)
	}
	if rep.Derived.Hash == Evaluate(labConfig(), alignedSnapshot(t), labEDA()).Derived.Hash {
		t.Fatal("the derived GroupTags are part of the hash")
	}
}

func TestAGroupNameThatIsNotATagNameIsShownAndNotDerived(t *testing.T) {
	snap := alignedSnapshot(t)
	g := snap.Groups["web-servers"]
	g.Name = "web_servers"
	snap.Groups["web_servers"] = g
	delete(snap.Groups, "web-servers")
	for i := range snap.Rules {
		for j, d := range snap.Rules[i].Destination {
			if d == "web-servers" {
				snap.Rules[i].Destination[j] = "web_servers"
			}
		}
	}
	rep := Evaluate(labConfig(), snap, taggedEDA())
	if w := group(t, rep, "web_servers"); w.State != GroupNoTag || !hasReason(w.Reasons, "GROUPTAG_NAME_INVALID: web_servers") {
		t.Fatalf("web_servers %+v", w)
	}
	for _, d := range rep.Derived.GroupTags {
		if d.AddressGroup == "web_servers" {
			t.Fatalf("derived %+v", d)
		}
	}
}

func TestResolvedTagsAreFabricEnforceableUnderTheBuiltInProfile(t *testing.T) {
	rep := Evaluate(labConfig(), alignedSnapshot(t), taggedEDA())
	if len(rep.Reasons) != 0 || rep.CompatibilityProfile != Profile {
		t.Fatalf("reasons %v profile %q", rep.Reasons, rep.CompatibilityProfile)
	}
	blue := rule(t, rep, "EDA-RED-to-BLUE-ALLOW")
	if !blue.Eligible || blue.Classification != FabricEnforceable || blue.InspectionRequirement != "FABRIC" ||
		blue.TranslationState != "VALIDATED" || len(blue.Reasons) != 0 {
		t.Fatalf("RED to BLUE %+v", blue)
	}
	if green := rule(t, rep, "EDA-RED-to-GREEN-DENY"); !green.Eligible || green.Classification != FabricEnforceableDeny {
		t.Fatalf("RED to GREEN %+v", green)
	}
}

func TestAppIDMovesARuleToNGFWAndBack(t *testing.T) {
	cfg := labConfig()
	snap := alignedSnapshot(t)
	snap.Rules[0].Application = []string{"web-browsing"}
	r := rule(t, Evaluate(cfg, snap, taggedEDA()), "EDA-RED-to-BLUE-ALLOW")
	if r.Classification != NGFWRequired || r.InspectionRequirement != "NGFW" || !r.PathRequirement || r.Candidate != "" {
		t.Fatalf("App-ID rule %+v", r)
	}
	if r.PathState != "NOT_MANAGED" || r.BypassAuthorisation != "NOT_AUTHORISED" {
		t.Fatalf("NGFW_REQUIRED creates no path: %+v", r)
	}
	snap.Rules[0].Application = []string{"any"}
	if r := rule(t, Evaluate(cfg, snap, taggedEDA()), "EDA-RED-to-BLUE-ALLOW"); r.Candidate != FabricEnforceable || r.PathRequirement {
		t.Fatalf("back to L4 only %+v", r)
	}
}

func TestNGFWSemanticsNeverBecomeACandidate(t *testing.T) {
	cfg := labConfig()
	for name, change := range map[string]func(*Rule){
		"user":     func(r *Rule) { r.SourceUser = []string{"corp\\alice"} },
		"url":      func(r *Rule) { r.Category = []string{"social-networking"} },
		"profiles": func(r *Rule) { r.Profiles = true },
		"hip":      func(r *Rule) { r.SourceHIP = []string{"managed"} },
	} {
		snap := alignedSnapshot(t)
		change(&snap.Rules[0])
		if r := rule(t, Evaluate(cfg, snap, taggedEDA()), "EDA-RED-to-BLUE-ALLOW"); r.Classification != NGFWRequired || r.Candidate != "" {
			t.Fatalf("%s: %+v", name, r)
		}
	}
	for name, change := range map[string]func(*Rule){
		"unknown field": func(r *Rule) { r.Extra = []string{"source-imei"} },
		"reset action":  func(r *Rule) { r.Action = "reset-both" },
		"schedule":      func(r *Rule) { r.Schedule = "office-hours" },
		"negated dst":   func(r *Rule) { r.NegateDestination = true },
		"two sources":   func(r *Rule) { r.Source = []string{"eda-red", "eda-green"} },
		"any source":    func(r *Rule) { r.Source = []string{"any"} },
		"predefined":    func(r *Rule) { r.Service = []string{"service-http"} },
	} {
		snap := alignedSnapshot(t)
		change(&snap.Rules[0])
		if r := rule(t, Evaluate(cfg, snap, taggedEDA()), "EDA-RED-to-BLUE-ALLOW"); r.Classification != Unsupported || r.Candidate != "" || r.Eligible {
			t.Fatalf("%s: %+v", name, r)
		}
	}
}

func TestEmptyMembershipBlocksTheGroup(t *testing.T) {
	snap := alignedSnapshot(t)
	g := snap.Groups["eda-green"]
	g.Static = nil
	snap.Groups["eda-green"] = g
	rep := Evaluate(labConfig(), snap, taggedEDA())
	if green := group(t, rep, "eda-green"); green.State != GroupEmpty {
		t.Fatalf("GREEN %+v", green)
	}
	if r := rule(t, rep, "EDA-RED-to-GREEN-DENY"); r.DerivedEntries != 0 || !hasReason(r.Reasons, "IDENTITY_UNRESOLVED") {
		t.Fatalf("RED to GREEN %+v", r)
	}
}

func TestIncompleteOrChangingSourceIsStale(t *testing.T) {
	for name, snap := range map[string]Snapshot{
		"membership read failed": NormalisePAN("vsys1", "19", "19", labSections(t), map[string]string{"dag-runtime": "op failed"}),
		"commit during read":     NormalisePAN("vsys1", "19", "20", labSections(t), nil),
		"malformed rules": func() Snapshot {
			s := labSections(t)
			s["rules"] = "<response status=\"success\"><result><rules><entry"
			return NormalisePAN("vsys1", "19", "19", s, nil)
		}(),
		"unauthorised": func() Snapshot {
			s := labSections(t)
			raw, _ := os.ReadFile(filepath.Join("testdata", "pan", "err-unauthorised.xml"))
			s["rules"] = string(raw)
			return NormalisePAN("vsys1", "19", "19", s, nil)
		}(),
	} {
		rep := Evaluate(labConfig(), snap, labEDA())
		if snap.Complete || rep.SourceHealth != SourceStale || len(rep.Rules) != 0 || len(snap.Problems) == 0 {
			t.Fatalf("%s: complete=%v health=%s rules=%d problems=%v", name, snap.Complete, rep.SourceHealth, len(rep.Rules), snap.Problems)
		}
	}
}

func TestSameSourceGivesTheSameReport(t *testing.T) {
	a, _ := json.Marshal(Evaluate(labConfig(), labSnapshot(t), labEDA()))
	b, _ := json.Marshal(Evaluate(labConfig(), labSnapshot(t), labEDA()))
	if string(a) != string(b) {
		t.Fatal("same input, different report")
	}
	s := labSections(t)
	s["registered-ip"] = strings.Replace(s["registered-ip"], "10.31.2.10", "10.31.2.11", 1)
	other := NormalisePAN("vsys1", "19", "19", s, nil)
	first := labSnapshot(t)
	if other.MembershipObservationID == first.MembershipObservationID || other.PolicyRevision != first.PolicyRevision {
		t.Fatal("a registered IP change is a new membership observation at the same config version")
	}
	if Evaluate(labConfig(), other, labEDA()).CorrelationID == Evaluate(labConfig(), first, labEDA()).CorrelationID {
		t.Fatal("correlation ID must follow the membership observation")
	}
}

func TestUnreadableMicrosegmentationAppBlocksEveryRule(t *testing.T) {
	eda := taggedEDA()
	eda.GroupTagsReadable = false
	rep := Evaluate(labConfig(), alignedSnapshot(t), eda)
	if !hasReason(rep.Reasons, "MICROSEGMENTATION_APP_UNAVAILABLE") || len(rep.Derived.Policy.Entries) != 0 {
		t.Fatalf("reasons %v", rep.Reasons)
	}
	if r := rule(t, rep, "EDA-RED-to-GREEN-DENY"); !hasReason(r.Reasons, "SCOPE_INVALID") || r.Eligible {
		t.Fatalf("%+v", r)
	}
}
