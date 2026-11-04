package policy

import (
	"net/netip"
	"strings"
)

// steer is one row per source and destination subnet pair of every rule
// tagged SteerTag, in rule order. Steering is policy-based routing on the
// fabric, so both sides must be whole IRB or routed subnets on one router and
// the firewall needs an interface on that router to hairpin the traffic
// through. Anything else is REFUSED with the reason, never widened.
func (e evaluator) steer(eda EDAView) []SteerEntry {
	var out []SteerEntry
	for _, r := range e.snap.Rules {
		if !contains(r.Tags, SteerTag) {
			continue
		}
		refuse := func(reasons ...string) {
			out = append(out, SteerEntry{Rule: r.Name, RuleID: r.ID, State: Refused, Reasons: reasons})
		}
		if r.Disabled {
			refuse("RULE_DISABLED")
			continue
		}
		if r.NegateSource || r.NegateDestination {
			refuse("NEGATED_ADDRESS")
			continue
		}
		src, srcWhy := e.steerSubnets("source", r.Source, eda)
		dst, dstWhy := e.steerSubnets("destination", r.Destination, eda)
		if why := append(srcWhy, dstWhy...); len(why) > 0 {
			refuse(why...)
			continue
		}
		for _, s := range src {
			for _, d := range dst {
				out = append(out, e.steerPair(r, s, d, eda))
			}
		}
	}
	return out
}

func (e evaluator) steerPair(r Rule, s, d Subnet, eda EDAView) SteerEntry {
	row := SteerEntry{
		Rule: r.Name, RuleID: r.ID, State: Refused,
		Source:      SteerSide{Prefix: s.Prefix.String(), VirtualNetwork: s.VirtualNetwork, Gateway: s.Gateway},
		Destination: SteerSide{Prefix: d.Prefix.String(), VirtualNetwork: d.VirtualNetwork, Gateway: d.Gateway},
	}
	switch {
	case s.Prefix == d.Prefix:
		row.Reasons = []string{"SAME_SUBNET: " + s.Prefix.String() + " is bridged, not routed"}
		return row
	case s.Router == "" || s.Router != d.Router:
		row.Reasons = []string{"DIFFERENT_ROUTERS: " + s.Router + " and " + d.Router + "; only same-VRF steering is supported"}
		return row
	}
	hop, ok := hopOn(s.Router, eda)
	if !ok {
		row.Reasons = []string{"NO_FIREWALL_INTERFACE: firewall " + e.cfg.Firewall + " has no interface on router " + s.Router}
		return row
	}
	for _, p := range []netip.Prefix{s.Prefix, d.Prefix} {
		if p.Contains(hop.Address) {
			row.Reasons = []string{"FIREWALL_LINK: " + p.String() + " is the firewall interface subnet"}
			return row
		}
	}
	row.State, row.Router, row.NextHop, row.HopNode = Steered, s.Router, hop.Address.String(), hop.Node
	return row
}

// steerSubnets resolves one side of a rule to whole fabric subnets. Every
// address must equal an IRB or routed subnet: a host or part of a subnet
// cannot be steered on its own, as the whole subnet would follow it.
func (e evaluator) steerSubnets(side string, names []string, eda EDAView) ([]Subnet, []string) {
	if isAny(names) {
		return nil, []string{"ANY_" + strings.ToUpper(side)}
	}
	prefixes, ok := e.prefixesOf(names)
	if !ok {
		return nil, []string{"UNRESOLVED_" + strings.ToUpper(side) + ": " + strings.Join(names, ",")}
	}
	if len(prefixes) == 0 {
		return nil, []string{"EMPTY_" + strings.ToUpper(side) + ": " + strings.Join(names, ",")}
	}
	var out []Subnet
	var why []string
	seen := map[netip.Prefix]bool{}
	for _, p := range prefixes {
		if seen[p] {
			continue
		}
		seen[p] = true
		s, found := subnetEqual(p, eda)
		if !found {
			why = append(why, "NOT_A_FABRIC_SUBNET: "+p.String()+" is not a whole IRB or routed subnet")
			continue
		}
		out = append(out, s)
	}
	return out, why
}

func subnetEqual(p netip.Prefix, eda EDAView) (Subnet, bool) {
	for _, s := range eda.Subnets {
		if s.Prefix == p && s.Gateway != "" {
			return s, true
		}
	}
	return Subnet{}, false
}

// hopOn is the firewall interface whose address is in a subnet of router.
func hopOn(router string, eda EDAView) (Hop, bool) {
	for _, h := range eda.Hops {
		for _, s := range eda.Subnets {
			if s.Router == router && s.Prefix.Contains(h.Address) {
				return h, true
			}
		}
	}
	return Hop{}, false
}

func countSteered(rows []SteerEntry) int {
	n := 0
	for _, r := range rows {
		if r.State == Steered {
			n++
		}
	}
	return n
}
