package policy

import (
	"net/netip"
	"regexp"
	"sort"
	"strings"
)

type boundGroup struct {
	binding         binding
	result          GroupResult
	virtualNetworks []string
}

// tagName is a valid GroupTag name: a lowercase DNS label.
var tagName = regexp.MustCompile(`^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$`)

// discover lists every address group an exported rule names, with the
// GroupTag of the same name, who makes that GroupTag, and its association
// targets. Names are not translated: a group named in upper case has no
// GroupTag. The firewall defines the policy and its groups; the operator
// decides where the GroupTags attach. Nothing is configured per group.
func discover(cfg Config, snap Snapshot, eda EDAView) []binding {
	marker := cfg.Profile().ExportMarker
	seen := map[string]bool{}
	var out []binding
	for _, r := range snap.Rules {
		if !exported(marker, r) {
			continue
		}
		for _, name := range append(append([]string{}, r.Source...), r.Destination...) {
			if _, ok := snap.Groups[name]; !ok || seen[name] {
				continue
			}
			seen[name] = true
			tag := name
			source := TagDerived
			switch owner := eda.ClaimedTags[tag]; {
			case eda.GroupTags[tag]:
				source = TagOperator
			case owner != "" && owner != cfg.Firewall:
				source = TagClaimedBy + owner
			}
			out = append(out, binding{AddressGroup: name, GroupTag: tag, TagSource: source, Targets: sorted(eda.TagTargets[tag])})
		}
	}
	return out
}

// evaluateGroups checks each discovered group against its GroupTag. A group
// resolves when its name is already a GroupTag name, the GroupTag exists or
// is derived, its AssociationPolicies attach it to known targets, and every
// firewall member is exactly the subnet of attachments that carry this
// GroupTag and no other. The fabric then tags the same hosts the firewall
// rule matches. A host member is never accepted: the fabric tags attachments,
// not addresses, so a /32 would tag every other host behind it.
func evaluateGroups(bindings []binding, snap Snapshot, eda EDAView) ([]GroupResult, map[string]*boundGroup) {
	bound := map[string]*boundGroup{}
	order := make([]*boundGroup, 0, len(bindings))
	prefixes := map[string][]netip.Prefix{}
	targetOwner := map[string][]string{}
	tagsOn := map[string][]string{}
	for tag, keys := range eda.TagTargets {
		for _, key := range keys {
			tagsOn[key] = append(tagsOn[key], tag)
		}
	}
	for _, b := range bindings {
		g := snap.Groups[b.AddressGroup]
		res := GroupResult{AddressGroup: b.AddressGroup, GroupTag: b.GroupTag, Dynamic: g.Dynamic, Filter: g.Filter}
		bg := &boundGroup{binding: b}
		tagged := false
		switch {
		case !eda.GroupTagsReadable:
			res.Reasons = append(res.Reasons, "GROUPTAG_UNREADABLE")
		case b.GroupTag != strings.ToLower(b.GroupTag):
			res.State = GroupNoTag
			res.Reasons = append(res.Reasons, "GROUP_NAME_NOT_LOWERCASE: "+b.AddressGroup)
		case b.TagSource == TagDerived && !tagName.MatchString(b.GroupTag):
			res.State = GroupNoTag
			res.Reasons = append(res.Reasons, "GROUPTAG_NAME_INVALID: "+b.GroupTag)
		default:
			tagged = true
			res.TagSource = b.TagSource
		}
		if tagged {
			bg.virtualNetworks = tagTargets(b, eda, targetOwner, &res)
			res.VirtualNetworks = bg.virtualNetworks
		}
		members := append([]Member{}, g.Members...)
		if !g.Dynamic {
			for _, name := range g.Static {
				members = append(members, Member{Name: name, Type: "address-object"})
			}
		}
		for _, m := range members {
			mr, prefix, subnet := resolveMember(m, snap, eda, &res)
			if mr.State == MemberInScope && tagged && len(b.Targets) > 0 {
				mr.State = covered(m.Name, subnet, b.GroupTag, eda, tagsOn, &res)
			}
			res.Members = append(res.Members, mr)
			if prefix.IsValid() && tagged {
				prefixes[b.AddressGroup] = append(prefixes[b.AddressGroup], prefix)
			}
		}
		if len(members) == 0 {
			res.State = GroupEmpty
			res.Reasons = append(res.Reasons, "EMPTY_MEMBERSHIP")
		}
		// An unattached group that cannot translate either never reaches the
		// fabric, so it does not take part in the overlap check.
		if len(b.Targets) == 0 && !notAttachedOnly(res) {
			delete(prefixes, b.AddressGroup)
		}
		bg.result = res
		bound[b.AddressGroup] = bg
		order = append(order, bg)
	}
	keys := make([]string, 0, len(targetOwner))
	for key := range targetOwner {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	for _, key := range keys {
		if groups := dedupe(targetOwner[key]); len(groups) > 1 {
			for _, name := range groups {
				bound[name].result.Reasons = append(bound[name].result.Reasons, "TARGET_SHARED: "+key+" by "+strings.Join(groups, ","))
			}
		}
	}
	for i, a := range order {
		for _, b := range order[i+1:] {
			if prefixesOverlap(prefixes[a.binding.AddressGroup], prefixes[b.binding.AddressGroup]) {
				a.result.Reasons = append(a.result.Reasons, "OVERLAPPING_MEMBERSHIP: "+b.binding.AddressGroup)
				b.result.Reasons = append(b.result.Reasons, "OVERLAPPING_MEMBERSHIP: "+a.binding.AddressGroup)
			}
		}
	}
	out := make([]GroupResult, 0, len(order))
	for _, bg := range order {
		if bg.result.State == "" {
			switch {
			case len(bg.result.Reasons) == 0:
				bg.result.State = GroupResolved
			case notAttachedOnly(bg.result):
				bg.result.State = GroupNotAttached
				bg.virtualNetworks = memberNetworks(bg.result.Members)
				bg.result.VirtualNetworks = bg.virtualNetworks
			default:
				bg.result.State = GroupUnresolved
			}
		}
		out = append(out, bg.result)
	}
	return out, bound
}

// notAttachedOnly is true when the only thing a group lacks is an
// AssociationPolicy: every member equals exactly one fabric subnet.
func notAttachedOnly(res GroupResult) bool {
	if len(res.Reasons) != 1 || !strings.HasPrefix(res.Reasons[0], "GROUPTAG_NOT_ASSOCIATED: ") || len(res.Members) == 0 {
		return false
	}
	for _, m := range res.Members {
		if m.State != MemberInScope {
			return false
		}
	}
	return true
}

func memberNetworks(members []MemberResult) []string {
	var out []string
	for _, m := range members {
		out = append(out, m.VirtualNetworks...)
	}
	return sorted(dedupe(out))
}

// tagTargets resolves the AssociationPolicy targets of a group's GroupTag to
// virtual networks. A target carrying two discovered GroupTags is reported on
// both groups.
func tagTargets(b binding, eda EDAView, owner map[string][]string, res *GroupResult) []string {
	if eda.TagSelectors[b.GroupTag] {
		res.Reasons = append(res.Reasons, "ASSOCIATION_SELECTOR_NOT_EXPANDED: "+b.GroupTag)
	}
	if len(b.Targets) == 0 {
		if !eda.TagSelectors[b.GroupTag] {
			res.Reasons = append(res.Reasons, "GROUPTAG_NOT_ASSOCIATED: "+b.GroupTag)
		}
		return nil
	}
	vnets := map[string]bool{}
	for _, key := range b.Targets {
		a, ok := eda.Attachments[key]
		if !ok {
			res.Reasons = append(res.Reasons, "TARGET_NOT_FOUND: "+key)
			continue
		}
		owner[key] = append(owner[key], b.AddressGroup)
		vnets[a.VirtualNetwork] = true
	}
	out := make([]string, 0, len(vnets))
	for v := range vnets {
		out = append(out, v)
	}
	sort.Strings(out)
	return out
}

// covered checks that the attachments behind a member's subnet carry the
// group's GroupTag and no other, so the fabric tags exactly the subnet.
// None of them tagged is MEMBER_OUTSIDE_TAG_TARGETS; some untagged, or also
// carrying another GroupTag, is SUBNET_SPLIT_ACROSS_TAGS.
func covered(member string, s Subnet, tag string, eda EDAView, tagsOn map[string][]string, res *GroupResult) string {
	keys := subnetAttachments(s, eda)
	var split []string
	hits := 0
	for _, key := range keys {
		has := false
		var others []string
		for _, t := range tagsOn[key] {
			if t == tag {
				has = true
			} else {
				others = append(others, t)
			}
		}
		if has {
			hits++
		} else {
			split = append(split, key+" is not "+tag)
		}
		if len(others) > 0 {
			sort.Strings(others)
			split = append(split, key+" is also "+strings.Join(dedupe(others), ","))
		}
	}
	switch {
	case hits == 0:
		res.Reasons = append(res.Reasons, "MEMBER_OUTSIDE_TAG_TARGETS: "+member)
		return MemberCrossScope
	case len(split) > 0:
		for _, x := range split {
			res.Reasons = append(res.Reasons, "SUBNET_SPLIT_ACROSS_TAGS: "+member+" "+x)
		}
		return MemberSplit
	}
	return MemberInScope
}

// subnetAttachments are the attachments that put hosts in a subnet: its
// routed interface, or every VLAN and bridge interface of its bridge domain.
// IRB interfaces are not among them; tagging one tags the gateway.
func subnetAttachments(s Subnet, eda EDAView) []string {
	if s.Attachment != "" {
		return []string{s.Attachment}
	}
	var out []string
	for key, a := range eda.Attachments {
		if a.VirtualNetwork == s.VirtualNetwork && a.BridgeDomain == s.BridgeDomain &&
			(strings.HasPrefix(key, "vlan/") || strings.HasPrefix(key, "bridgeinterface/")) {
			out = append(out, key)
		}
	}
	sort.Strings(out)
	return out
}

// resolveMember finds the address of one member and the subnet it names.
// Only an IPv4 prefix that equals one IRB or routed-interface subnet is in
// scope. This validates placement only. It never creates or infers an EDA
// identity from the address.
func resolveMember(m Member, snap Snapshot, eda EDAView, res *GroupResult) (MemberResult, netip.Prefix, Subnet) {
	out := MemberResult{Name: m.Name, Type: m.Type, State: MemberUnresolved}
	var value string
	switch m.Type {
	case "address-object":
		a, ok := snap.Addresses[m.Name]
		if !ok {
			res.Reasons = append(res.Reasons, "MEMBER_NOT_FOUND: "+m.Name)
			return out, netip.Prefix{}, Subnet{}
		}
		if a.Kind != "ip-netmask" {
			res.Reasons = append(res.Reasons, "MEMBER_TYPE_NOT_IN_V1: "+m.Name+" "+a.Kind)
			return out, netip.Prefix{}, Subnet{}
		}
		value = a.Value
	case "registered-ip":
		value = m.Name
	default:
		res.Reasons = append(res.Reasons, "MEMBER_TYPE_NOT_IN_V1: "+m.Name+" "+m.Type)
		return out, netip.Prefix{}, Subnet{}
	}
	prefix, err := parsePrefix(value)
	if err != nil {
		res.Reasons = append(res.Reasons, "MEMBER_ADDRESS_INVALID: "+m.Name)
		return out, netip.Prefix{}, Subnet{}
	}
	out.Address = prefix.String()
	if !prefix.Addr().Is4() {
		res.Reasons = append(res.Reasons, "ADDRESS_FAMILY_NOT_IN_V1: "+m.Name)
		return out, prefix, Subnet{}
	}
	if prefix.Bits() == 32 {
		out.State = MemberHost
		res.Reasons = append(res.Reasons, "HOST_MEMBER_NOT_SUPPORTED: "+m.Name)
		return out, prefix, Subnet{}
	}
	var match []Subnet
	overlaps := false
	seen := map[string]bool{}
	for _, s := range eda.Subnets {
		switch {
		case s.Prefix == prefix:
			match = append(match, s)
			if !seen[s.VirtualNetwork] {
				seen[s.VirtualNetwork] = true
				out.VirtualNetworks = append(out.VirtualNetworks, s.VirtualNetwork)
			}
		case s.Prefix.Overlaps(prefix):
			overlaps = true
		}
	}
	sort.Strings(out.VirtualNetworks)
	switch {
	case len(match) == 0 && overlaps:
		out.State = MemberNotSubnet
		res.Reasons = append(res.Reasons, "SUBNET_NOT_ATTACHMENT: "+m.Name)
	case len(match) == 0:
		out.State = MemberUnmanaged
		res.Reasons = append(res.Reasons, "UNMANAGED_MEMBER: "+m.Name)
	case len(match) > 1:
		out.State = MemberAmbiguous
		res.Reasons = append(res.Reasons, "AMBIGUOUS_SCOPE: "+m.Name)
	default:
		out.State = MemberInScope
		return out, prefix, match[0]
	}
	return out, prefix, Subnet{}
}
