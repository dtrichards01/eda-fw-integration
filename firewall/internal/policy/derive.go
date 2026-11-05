package policy

import (
	"sort"
	"strconv"
	"strings"
)

// derive makes a GroupTag of every address group whose tag this firewall
// owns and a translated rule uses, and translates every fabric-enforceable rule into entries of one
// MicroSegmentationPolicy, in rule order. Each rule maps one-for-one: one
// source GroupTag, one destination GroupTag, and one entry per protocol and
// port. Nothing is merged or widened. The policy applies to the virtual
// networks where the AssociationPolicies attach the GroupTags it uses, and
// for a GroupTag not attached yet, the virtual networks of its subnets.
func (e evaluator) derive(rules []RuleResult, groups []GroupResult, eda EDAView) *Derived {
	d := &Derived{
		Profile: Profile,
		Policy:  DerivedPolicy{Name: PolicyPrefix + e.cfg.Firewall, VirtualNetworks: []string{}, Entries: []DerivedEntry{}},
	}
	byID := map[string]Rule{}
	for _, r := range e.snap.Rules {
		byID[r.ID] = r
	}
	vnets := map[string]bool{}
	for i := range rules {
		res := &rules[i]
		if !res.Eligible || (res.Classification != FabricEnforceable && res.Classification != FabricEnforceableDeny) {
			continue
		}
		rule, ok := byID[res.ID]
		if !ok || len(rule.Source) != 1 || len(rule.Destination) != 1 {
			continue
		}
		src, dst := e.bound[rule.Source[0]], e.bound[rule.Destination[0]]
		if src == nil || dst == nil {
			continue
		}
		entries, ok := e.entries(rule, src.binding.GroupTag, dst.binding.GroupTag)
		if !ok {
			res.Eligible = false
			res.Classification = Unsupported
			res.InspectionRequirement = "UNSUPPORTED"
			res.TranslationState = "EVALUATED"
			res.Reasons = append(res.Reasons, "PORT_NOT_TRANSLATABLE")
			continue
		}
		res.DerivedEntries = len(entries)
		res.TranslationState = "VALIDATED"
		d.Policy.Entries = append(d.Policy.Entries, entries...)
		for _, v := range append(append([]string{}, src.virtualNetworks...), dst.virtualNetworks...) {
			vnets[v] = true
		}
	}
	used := map[string]bool{}
	for _, entry := range d.Policy.Entries {
		used[entry.SourceGroupTag], used[entry.DestinationGroupTag] = true, true
	}
	made := map[string]bool{}
	for _, g := range groups {
		if g.TagSource == TagDerived && used[g.GroupTag] && !made[g.GroupTag] {
			made[g.GroupTag] = true
			d.GroupTags = append(d.GroupTags, DerivedGroupTag{Name: g.GroupTag, AddressGroup: g.AddressGroup})
		}
	}
	for v := range vnets {
		d.Policy.VirtualNetworks = append(d.Policy.VirtualNetworks, v)
	}
	d.Policy.VirtualNetworks = sorted(d.Policy.VirtualNetworks)
	d.Steering = e.steer(eda)
	d.Hash = shortHash(Derived{Profile: d.Profile, GroupTags: d.GroupTags, Policy: d.Policy, Steering: d.Steering})
	for _, v := range d.Policy.VirtualNetworks {
		for _, r := range eda.Routers[v] {
			if r.Type != RouterTypeEVPN {
				d.Blockers = append(d.Blockers, "ROUTER_NOT_EVPN: "+v+"/"+r.Name+" is "+r.Type)
			}
		}
	}
	return d
}

// entries is one entry per service protocol, destination port part, and
// source port part. Service any is one entry for every IPv4 protocol.
func (e evaluator) entries(rule Rule, src, dst string) ([]DerivedEntry, bool) {
	forward := "Accept"
	if actionClass(rule.Action) == "deny" {
		forward = "Drop"
	}
	base := DerivedEntry{
		Rule: rule.Name, RuleID: rule.ID, Description: e.cfg.Firewall + " rule " + rule.Name,
		SourceGroupTag: src, DestinationGroupTag: dst, Forward: forward, Bidirectional: forward == "Accept",
	}
	if isAny(rule.Service) {
		return []DerivedEntry{base}, true
	}
	services, unresolved := e.expandServices(rule.Service)
	if len(unresolved) > 0 || len(services) == 0 {
		return nil, false
	}
	var out []DerivedEntry
	for _, s := range services {
		srcParts := []string{""}
		if strings.TrimSpace(s.SourcePorts) != "" {
			srcParts = strings.Split(s.SourcePorts, ",")
		}
		for _, dp := range strings.Split(s.Ports, ",") {
			for _, sp := range srcParts {
				entry := base
				entry.Protocol = strings.ToUpper(s.Protocol)
				var ok bool
				if entry.DestinationPortNumber, entry.DestinationPortRange, ok = port(dp); !ok {
					return nil, false
				}
				if strings.TrimSpace(sp) != "" {
					if entry.SourcePortNumber, entry.SourcePortRange, ok = port(sp); !ok {
						return nil, false
					}
				}
				out = append(out, entry)
			}
		}
	}
	return out, true
}

// port is a single port number or an n-m range with n < m.
func port(part string) (int, string, bool) {
	part = strings.TrimSpace(part)
	lo, hi, isRange := strings.Cut(part, "-")
	a, err := strconv.Atoi(lo)
	if err != nil || a < 1 || a > 65535 {
		return 0, "", false
	}
	if !isRange {
		return a, "", true
	}
	b, err := strconv.Atoi(hi)
	if err != nil || b > 65535 || b < a {
		return 0, "", false
	}
	if a == b {
		return a, "", true
	}
	return 0, strconv.Itoa(a) + "-" + strconv.Itoa(b), true
}

func sorted(in []string) []string {
	out := append([]string{}, in...)
	sort.Strings(out)
	return out
}
