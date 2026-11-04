package policy

import (
	"net/netip"
	"strings"
)

// steer is one row per source and destination pair of every rule tagged
// SteerTag, in rule order. Steering is policy-based routing on the fabric, so
// each side must be a whole IRB or routed subnet, or a host or range inside
// one, and both sides must be on one router where the firewall has an
// interface to hairpin the traffic through. A side may be a dynamic address
// group: its runtime members are steered as hosts, so tagging an IP on the
// firewall starts WATCH without a commit. Anything else is REFUSED with the
// reason, never widened.
func (e evaluator) steer(eda EDAView) []SteerEntry {
	var out []SteerEntry
	for _, r := range e.snap.Rules {
		if !contains(r.Tags, SteerTag) {
			continue
		}
		row := func(state string, reasons ...string) {
			out = append(out, SteerEntry{Rule: r.Name, RuleID: r.ID, State: state, Reasons: reasons})
		}
		if r.Disabled {
			row(Refused, "RULE_DISABLED")
			continue
		}
		if r.NegateSource || r.NegateDestination {
			row(Refused, "NEGATED_ADDRESS")
			continue
		}
		src, srcWhy, srcIdle := e.steerSides("source", r.Source, eda)
		dst, dstWhy, dstIdle := e.steerSides("destination", r.Destination, eda)
		if why := append(srcWhy, dstWhy...); len(why) > 0 {
			row(Refused, why...)
			continue
		}
		if idle := append(srcIdle, dstIdle...); len(idle) > 0 {
			row(Armed, idle...)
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

// steerSide is one side of a steered pair: Prefix is the whole subnet or a
// host or range inside it.
type steerSide struct {
	Prefix netip.Prefix
	Subnet Subnet
}

func (s steerSide) side() SteerSide {
	out := SteerSide{Prefix: s.Prefix.String(), VirtualNetwork: s.Subnet.VirtualNetwork, Gateway: s.Subnet.Gateway}
	if s.Prefix != s.Subnet.Prefix {
		out.Subnet = s.Subnet.Prefix.String()
	}
	return out
}

func (e evaluator) steerPair(r Rule, s, d steerSide, eda EDAView) SteerEntry {
	row := SteerEntry{Rule: r.Name, RuleID: r.ID, State: Refused, Source: s.side(), Destination: d.side()}
	router := s.Subnet.Router
	switch {
	case s.Subnet.Prefix == d.Subnet.Prefix:
		row.Reasons = []string{"SAME_SUBNET: " + s.Subnet.Prefix.String() + " is bridged, not routed"}
		return row
	case router == "" || router != d.Subnet.Router:
		row.Reasons = []string{"DIFFERENT_ROUTERS: " + router + " and " + d.Subnet.Router + "; only same-VRF steering is supported"}
		return row
	}
	hop, ok := hopOn(router, eda)
	if !ok {
		row.Reasons = []string{"NO_FIREWALL_INTERFACE: firewall " + e.cfg.Firewall + " has no interface on router " + router}
		return row
	}
	for _, p := range []netip.Prefix{s.Subnet.Prefix, d.Subnet.Prefix} {
		if p.Contains(hop.Address) {
			row.Reasons = []string{"FIREWALL_LINK: " + p.String() + " is the firewall interface subnet"}
			return row
		}
	}
	row.State, row.Router, row.NextHop, row.HopNode = Steered, router, hop.Address.String(), hop.Node
	row.Warnings = e.watchWarnings(s.Prefix, d.Prefix)
	return row
}

// steerSides resolves one side of a rule to fabric subnets, or hosts and
// ranges inside them. idle is set when the side is only dynamic groups with no
// members yet: the rule is armed and steers as soon as an IP is tagged.
func (e evaluator) steerSides(side string, names []string, eda EDAView) (out []steerSide, why, idle []string) {
	if isAny(names) {
		return nil, []string{"ANY_" + strings.ToUpper(side)}, nil
	}
	prefixes, ok := e.prefixesOf(names)
	if !ok {
		return nil, []string{"UNRESOLVED_" + strings.ToUpper(side) + ": " + strings.Join(names, ",")}, nil
	}
	if len(prefixes) == 0 {
		if e.allDynamic(names) {
			return nil, nil, []string{"NO_MEMBERS: dynamic group " + strings.Join(names, ",") + " has no members; tag an IP to steer it"}
		}
		return nil, []string{"EMPTY_" + strings.ToUpper(side) + ": " + strings.Join(names, ",")}, nil
	}
	seen := map[netip.Prefix]bool{}
	for _, p := range prefixes {
		if seen[p] {
			continue
		}
		seen[p] = true
		s, found := subnetContaining(p, eda)
		if !found {
			why = append(why, "NOT_IN_FABRIC_SUBNET: "+p.String()+" is not inside an IRB or routed subnet")
			continue
		}
		out = append(out, steerSide{Prefix: p, Subnet: s})
	}
	return out, why, nil
}

func (e evaluator) allDynamic(names []string) bool {
	for _, n := range names {
		if g, ok := e.snap.Groups[n]; !ok || !g.Dynamic {
			return false
		}
	}
	return true
}

// subnetContaining is the IRB or routed subnet p equals or lies inside.
func subnetContaining(p netip.Prefix, eda EDAView) (Subnet, bool) {
	for _, s := range eda.Subnets {
		if s.Gateway != "" && s.Prefix.Bits() <= p.Bits() && s.Prefix.Contains(p.Addr()) {
			return s, true
		}
	}
	return Subnet{}, false
}

// watchWarnings checks that the firewall holds steered traffic to the fabric
// policy. The fabric's entries come from the exported rules, so the firewall
// agrees with the fabric when, in rule order, every allow that matches the pair
// is an exported rule and the rest of the pair's traffic is then denied.
// Zones are not compared: steered traffic enters and leaves the firewall on
// the same interface.
func (e evaluator) watchWarnings(src, dst netip.Prefix) []string {
	var out []string
	pair := src.String() + " to " + dst.String()
	for _, r := range e.snap.Rules {
		if r.Disabled {
			continue
		}
		sp, okS := e.prefixesOf(r.Source)
		dp, okD := e.prefixesOf(r.Destination)
		if !okS || !okD {
			continue
		}
		negated := r.NegateSource || r.NegateDestination
		if !negated && covers(sp, src) && covers(dp, dst) && isAny(r.Application) && isAny(r.Service) {
			if isDenyAction(r.Action) {
				return out
			}
			return append(out, "WATCH_FALLTHROUGH_ALLOW: rule "+r.Name+" allows all remaining traffic from "+pair)
		}
		if isDenyAction(r.Action) || contains(r.Tags, ExportTag) {
			continue
		}
		if negated || (prefixesOverlap(sp, []netip.Prefix{src}) && prefixesOverlap(dp, []netip.Prefix{dst})) {
			out = append(out, "WATCH_ALLOW_NOT_IN_FABRIC: rule "+r.Name+" allows traffic from "+pair+" but is not exported to the fabric policy")
		}
	}
	return append(out, "WATCH_NO_DENY: no rule denies the rest of "+pair+"; the firewall's intrazone default allows it")
}

func covers(list []netip.Prefix, p netip.Prefix) bool {
	for _, x := range list {
		if x.Bits() <= p.Bits() && x.Contains(p.Addr()) {
			return true
		}
	}
	return false
}

func isDenyAction(a string) bool {
	switch a {
	case "deny", "drop", "reset-client", "reset-server", "reset-both":
		return true
	}
	return false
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
