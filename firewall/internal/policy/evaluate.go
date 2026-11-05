package policy

import (
	"fmt"
	"net/netip"
	"strconv"
	"strings"
)

// Group states.
const (
	GroupResolved   = "RESOLVED"
	GroupUnresolved = "UNRESOLVED"
	GroupEmpty      = "EMPTY_MEMBERSHIP"
	// GroupNotAttached is a group whose GroupTag and members are valid but
	// that no AssociationPolicy attaches yet. Its rules translate, scoped to
	// the virtual networks of its subnets, and match nothing until the
	// operator attaches the GroupTag.
	GroupNotAttached = "NOT_ATTACHED"
	// GroupNoTag is a firewall group that cannot become a GroupTag: its
	// rules are shown and never translated.
	GroupNoTag = "NO_GROUPTAG"
)

// Member states.
const (
	MemberInScope    = "IN_SCOPE"
	MemberCrossScope = "OUTSIDE_TAG_TARGETS"
	MemberAmbiguous  = "AMBIGUOUS_SCOPE"
	MemberUnmanaged  = "UNMANAGED"
	MemberUnresolved = "UNRESOLVED"
	// MemberHost is a /32. The fabric cannot tag one address.
	MemberHost = "HOST_NOT_SUPPORTED"
	// MemberNotSubnet overlaps an IRB or routed subnet without equalling it.
	MemberNotSubnet = "NOT_AN_ATTACHMENT_SUBNET"
	// MemberSplit is a subnet whose attachments do not all carry the group's
	// GroupTag, or also carry another.
	MemberSplit = "SPLIT_ACROSS_TAGS"
)

// Evaluate classifies every exported rule of one snapshot of one firewall,
// derives a GroupTag for each of its address groups the operator has not
// made, and translates the fabric-enforceable rules into one
// MicroSegmentationPolicy. It reads nothing and writes nothing. The
// built-in profile accepts only what a MicroSegmentationPolicy entry
// expresses one-for-one, so unknown capability never makes a rule
// fabric-enforceable.
func Evaluate(cfg Config, snap Snapshot, eda EDAView) Report {
	rep := NewReport(cfg)
	rep.Snapshot, rep.SourceHealth = snap, SourceOK
	if !snap.Complete {
		rep.SourceHealth = SourceStale
		rep.Message = "source snapshot incomplete; nothing is evaluated from it"
		rep.Summary.Rules = len(snap.Rules)
		return rep
	}
	if !eda.GroupTagsReadable {
		rep.Reasons = append(rep.Reasons, "MICROSEGMENTATION_APP_UNAVAILABLE")
	}
	groups, bound := evaluateGroups(discover(cfg, snap, eda), snap, eda)
	rep.Groups = groups
	ev := evaluator{cfg: cfg, snap: snap, bound: bound}
	rep.Rules = ev.rules(len(rep.Reasons) > 0)
	rep.Derived = ev.derive(rep.Rules, groups, eda)
	rep.VirtualNetworks = rep.Derived.Policy.VirtualNetworks
	rep.Summary = summarise(len(snap.Rules), rep.Rules)
	rep.Summary.Steered = countSteered(rep.Derived.Steering)
	rep.CorrelationID = "fwpol-" + shortHash([]string{Evaluator, cfg.Firewall, snap.PolicyRevision, snap.MembershipObservationID, snap.NormalisedHash})
	return rep
}

// Profile returns the vendor profile of a firewall. An unknown vendor gets an
// empty profile with no reader.
func (c Config) Profile() VendorProfile {
	vendor := c.Vendor
	if vendor == "" {
		vendor = "paloalto"
	}
	if p, ok := Vendors[vendor]; ok {
		return p
	}
	return VendorProfile{Vendor: vendor}
}

// ManagementScope is the vsys or VDOM read: the configured one, else the
// vendor default.
func (c Config) ManagementScope() string {
	if c.Scope != "" {
		return c.Scope
	}
	return c.Profile().DefaultScope
}

// NewReport is a report header for a firewall with nothing evaluated yet.
func NewReport(cfg Config) Report {
	p := cfg.Profile()
	return Report{
		Firewall: cfg.Firewall, Vendor: p.Vendor, ManagementMode: p.ManagementMode,
		ManagementScope: cfg.ManagementScope(),
		ExportTag:       ExportTag, ExportMarker: p.ExportMarker, CompatibilityProfile: Profile,
	}
}

// exported is whether a rule carries ExportTag in the vendor's marker.
func exported(marker string, r Rule) bool {
	if marker == MarkerSectionLabel {
		return r.Section == ExportTag
	}
	return contains(r.Tags, ExportTag)
}

type evaluator struct {
	cfg   Config
	snap  Snapshot
	bound map[string]*boundGroup
}

type ruleEval struct {
	rule     Rule
	result   RuleResult
	hard     []string
	ngfw     []string
	requires []string
	tagged   bool
}

func (e evaluator) rules(scopeInvalid bool) []RuleResult {
	evals := make([]*ruleEval, 0, len(e.snap.Rules))
	for _, r := range e.snap.Rules {
		evals = append(evals, e.dimensions(r))
	}
	for i, re := range evals {
		if !re.tagged || re.rule.Disabled {
			continue
		}
		for _, earlier := range evals[:i] {
			if earlier.rule.Disabled || !e.overlap(earlier.rule, re.rule) {
				continue
			}
			sameClass := actionClass(earlier.rule.Action) == actionClass(re.rule.Action)
			clean := earlier.tagged && len(earlier.hard) == 0 && len(earlier.ngfw) == 0
			if !sameClass || !clean {
				re.hard = append(re.hard, "PRECEDENCE_AMBIGUOUS: "+earlier.rule.Name)
			}
		}
	}
	out := make([]RuleResult, 0)
	for _, re := range evals {
		if !re.tagged {
			continue
		}
		if scopeInvalid && !re.rule.Disabled {
			re.hard = append(re.hard, "SCOPE_INVALID")
		}
		out = append(out, finish(re))
	}
	return out
}

func finish(re *ruleEval) RuleResult {
	res := re.result
	res.PathState = "NOT_MANAGED"
	res.BypassAuthorisation = "NOT_AUTHORISED"
	res.InspectionRequirement = "UNSUPPORTED"
	res.Classification = Unsupported
	if re.rule.Disabled {
		res.TranslationState = "DISCOVERED"
		res.Reasons = []string{"RULE_DISABLED"}
		return res
	}
	res.TranslationState = "EVALUATED"
	res.Requires = dedupe(re.requires)
	gaps := profileGaps(res.Requires)
	switch {
	case len(re.hard) > 0:
		res.Reasons = append(append([]string{}, re.hard...), re.ngfw...)
		if len(re.ngfw) == 0 && len(gaps) == 0 && onlyIdentityOrScope(re.hard) {
			res.Candidate = candidateFor(re.rule.Action)
		}
	case len(re.ngfw) > 0:
		res.Eligible = true
		res.Classification = NGFWRequired
		res.InspectionRequirement = "NGFW"
		res.PathRequirement = true
		res.Reasons = re.ngfw
	case len(gaps) > 0:
		res.Candidate = candidateFor(re.rule.Action)
		res.Reasons = gaps
	default:
		res.Eligible = true
		res.Candidate = candidateFor(re.rule.Action)
		res.Classification = res.Candidate
		res.InspectionRequirement = "FABRIC"
		res.TranslationState = "PROPOSED"
	}
	return res
}

// profileGaps lists what a rule needs that the built-in profile does not
// express one-for-one.
func profileGaps(requires []string) []string {
	var out []string
	for _, r := range requires {
		if !profileCapabilities[r] {
			out = append(out, "PROFILE_UNSUPPORTED: "+r)
		}
	}
	return out
}

// onlyIdentityOrScope is true when every rule dimension has a fabric
// candidate and only identity resolution or scope blocks it.
func onlyIdentityOrScope(reasons []string) bool {
	for _, r := range reasons {
		code, _, _ := strings.Cut(r, ":")
		switch code {
		case "IDENTITY_UNRESOLVED", "NO_GROUPTAG", "GROUPTAG_NOT_ASSOCIATED", "SCOPE_INVALID":
		default:
			return false
		}
	}
	return true
}

func candidateFor(action string) string {
	if actionClass(action) == "allow" {
		return FabricEnforceable
	}
	return FabricEnforceableDeny
}

func actionClass(action string) string {
	switch action {
	case "allow", "accept":
		return "allow"
	case "deny", "drop":
		return "deny"
	}
	return action
}

func (e evaluator) dimensions(r Rule) *ruleEval {
	re := &ruleEval{rule: r, tagged: exported(e.cfg.Profile().ExportMarker, r)}
	re.result = RuleResult{
		ID: r.ID, Name: r.Name, Position: r.Position, Enabled: !r.Disabled, Action: r.Action,
		From: r.From, To: r.To, Source: r.Source, Destination: r.Destination, Applications: r.Application,
	}
	for _, x := range r.Extra {
		re.hard = append(re.hard, "UNKNOWN_FIELD: "+x)
	}
	if r.NegateSource {
		re.hard = append(re.hard, "NEGATED_SOURCE")
	}
	if r.NegateDestination {
		re.hard = append(re.hard, "NEGATED_DESTINATION")
	}
	if r.Schedule != "" {
		re.hard = append(re.hard, "SCHEDULED: "+r.Schedule)
	}
	if r.RuleType != "" && r.RuleType != "universal" {
		re.hard = append(re.hard, "RULE_TYPE_NOT_IN_V1: "+r.RuleType)
	}
	switch actionClass(r.Action) {
	case "allow":
		re.requires = append(re.requires, "action.allow")
	case "deny":
		re.requires = append(re.requires, "action.deny")
	default:
		re.hard = append(re.hard, "UNSUPPORTED_ACTION: "+r.Action)
	}
	e.identity(re, "source", r.Source)
	e.identity(re, "destination", r.Destination)
	if !isAny(r.SourceUser) {
		re.ngfw = append(re.ngfw, "USER_ID: "+strings.Join(r.SourceUser, ","))
	}
	if !isAny(r.Category) {
		re.ngfw = append(re.ngfw, "URL_CATEGORY: "+strings.Join(r.Category, ","))
	}
	if !isAny(r.SourceHIP) || !isAny(r.DestinationHIP) {
		re.ngfw = append(re.ngfw, "HIP_PROFILE")
	}
	if r.Profiles {
		re.ngfw = append(re.ngfw, "SECURITY_PROFILE")
	}
	if !isAny(r.Application) {
		re.ngfw = append(re.ngfw, "APP_ID: "+strings.Join(r.Application, ","))
	}
	e.services(re)
	return re
}

// identity needs one address group whose GroupTag resolves. An address
// object or an unmatched group stays visible and is never translated.
func (e evaluator) identity(re *ruleEval, side string, members []string) {
	if isAny(members) {
		re.hard = append(re.hard, "ANY_"+strings.ToUpper(side))
		return
	}
	if len(members) != 1 {
		re.hard = append(re.hard, "MULTIPLE_"+strings.ToUpper(side)+"_OBJECTS")
		return
	}
	name := members[0]
	if bg, ok := e.bound[name]; ok {
		switch bg.result.State {
		case GroupResolved, GroupNotAttached:
		case GroupNoTag:
			if name != strings.ToLower(name) {
				re.hard = append(re.hard, "GROUP_NAME_NOT_LOWERCASE: "+name+" is not a GroupTag name, rename it in lower case on the firewall")
				break
			}
			re.hard = append(re.hard, "NO_GROUPTAG: "+name+" has no GroupTag "+bg.binding.GroupTag)
		case GroupUnresolved:
			if len(bg.result.Reasons) == 1 && strings.HasPrefix(bg.result.Reasons[0], "GROUPTAG_NOT_ASSOCIATED: ") {
				re.hard = append(re.hard, "GROUPTAG_NOT_ASSOCIATED: "+bg.binding.GroupTag+" has no AssociationPolicy")
				break
			}
			re.hard = append(re.hard, "IDENTITY_UNRESOLVED: "+name)
		default:
			re.hard = append(re.hard, "IDENTITY_UNRESOLVED: "+name)
		}
		re.requires = append(re.requires, "ipv4")
		return
	}
	if _, ok := e.snap.Addresses[name]; ok {
		re.hard = append(re.hard, "UNCONTROLLED_IDENTITY: "+name)
		return
	}
	re.hard = append(re.hard, "UNRESOLVED_OBJECT: "+name)
}

func (e evaluator) services(re *ruleEval) {
	svc := re.rule.Service
	switch {
	case isAny(svc):
		re.result.Services = []string{"any"}
		return
	case len(svc) == 1 && svc[0] == "application-default":
		re.result.Services = []string{"application-default"}
		re.ngfw = append(re.ngfw, "APP_DEFAULT_SERVICE")
		return
	}
	expanded, unresolved := e.expandServices(svc)
	for _, name := range unresolved {
		re.hard = append(re.hard, "UNRESOLVED_OBJECT: "+name)
	}
	for _, s := range expanded {
		re.result.Services = append(re.result.Services, s.Protocol+"/"+s.Ports)
		switch s.Protocol {
		case "tcp", "udp":
			re.requires = append(re.requires, s.Protocol+".destinationPort")
			if strings.Contains(s.Ports, "-") {
				re.requires = append(re.requires, s.Protocol+".destinationPortRange")
			}
			if s.SourcePorts != "" {
				re.requires = append(re.requires, s.Protocol+".sourcePort")
			}
		default:
			re.hard = append(re.hard, "UNSUPPORTED_PROTOCOL: "+s.Protocol)
		}
	}
}

// expandServices resolves service and service-group names. Predefined services
// such as service-http are not in the config and stay unresolved.
func (e evaluator) expandServices(names []string) ([]Service, []string) {
	var out []Service
	var unresolved []string
	seen := map[string]bool{}
	var walk func(name string, depth int)
	walk = func(name string, depth int) {
		if seen[name] || depth > 8 {
			return
		}
		seen[name] = true
		if s, ok := e.snap.Services[name]; ok {
			out = append(out, s)
			return
		}
		if members, ok := e.snap.ServiceGroups[name]; ok {
			for _, m := range members {
				walk(m, depth+1)
			}
			return
		}
		unresolved = append(unresolved, name)
	}
	for _, n := range names {
		walk(n, 0)
	}
	return out, unresolved
}

// overlap is true when an earlier rule could match some of the same traffic.
// Anything it cannot resolve counts as overlapping.
func (e evaluator) overlap(a, b Rule) bool {
	if a.NegateSource || a.NegateDestination || b.NegateSource || b.NegateDestination {
		return true
	}
	return listsOverlap(a.From, b.From) && listsOverlap(a.To, b.To) &&
		e.addressesOverlap(a.Source, b.Source) && e.addressesOverlap(a.Destination, b.Destination) &&
		listsOverlap(a.Application, b.Application) && e.servicesOverlap(a.Service, b.Service)
}

func listsOverlap(a, b []string) bool {
	if isAny(a) || isAny(b) {
		return true
	}
	for _, x := range a {
		if contains(b, x) {
			return true
		}
	}
	return false
}

func (e evaluator) addressesOverlap(a, b []string) bool {
	pa, okA := e.prefixesOf(a)
	pb, okB := e.prefixesOf(b)
	if !okA || !okB {
		return true
	}
	return prefixesOverlap(pa, pb)
}

func (e evaluator) prefixesOf(names []string) ([]netip.Prefix, bool) {
	if isAny(names) {
		return []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0")}, true
	}
	var out []netip.Prefix
	ok := true
	seen := map[string]bool{}
	var walk func(name string, depth int)
	walk = func(name string, depth int) {
		if seen[name] || depth > 8 {
			return
		}
		seen[name] = true
		if a, found := e.snap.Addresses[name]; found {
			p, err := parsePrefix(a.Value)
			if a.Kind != "ip-netmask" || err != nil {
				ok = false
				return
			}
			out = append(out, p)
			return
		}
		g, found := e.snap.Groups[name]
		if !found {
			ok = false
			return
		}
		for _, s := range g.Static {
			walk(s, depth+1)
		}
		for _, m := range g.Members {
			if m.Type == "registered-ip" {
				p, err := parsePrefix(m.Name)
				if err != nil {
					ok = false
					continue
				}
				out = append(out, p)
				continue
			}
			walk(m.Name, depth+1)
		}
	}
	for _, n := range names {
		walk(n, 0)
	}
	return out, ok
}

func (e evaluator) servicesOverlap(a, b []string) bool {
	if isAny(a) || isAny(b) || contains(a, "application-default") || contains(b, "application-default") {
		return true
	}
	sa, ua := e.expandServices(a)
	sb, ub := e.expandServices(b)
	if len(ua) > 0 || len(ub) > 0 {
		return true
	}
	for _, x := range sa {
		for _, y := range sb {
			if x.Protocol == y.Protocol && portsOverlap(x.Ports, y.Ports) {
				return true
			}
		}
	}
	return false
}

func portsOverlap(a, b string) bool {
	ra, okA := portRanges(a)
	rb, okB := portRanges(b)
	if !okA || !okB {
		return true
	}
	for _, x := range ra {
		for _, y := range rb {
			if x[0] <= y[1] && y[0] <= x[1] {
				return true
			}
		}
	}
	return false
}

func portRanges(s string) ([][2]int, bool) {
	var out [][2]int
	for _, part := range strings.Split(s, ",") {
		part = strings.TrimSpace(part)
		lo, hi, isRange := strings.Cut(part, "-")
		a, err := strconv.Atoi(lo)
		if err != nil {
			return nil, false
		}
		b := a
		if isRange {
			if b, err = strconv.Atoi(hi); err != nil {
				return nil, false
			}
		}
		out = append(out, [2]int{a, b})
	}
	return out, len(out) > 0
}

func prefixesOverlap(a, b []netip.Prefix) bool {
	for _, x := range a {
		for _, y := range b {
			if x.Overlaps(y) {
				return true
			}
		}
	}
	return false
}

func parsePrefix(v string) (netip.Prefix, error) {
	if strings.Contains(v, "/") {
		p, err := netip.ParsePrefix(v)
		if err != nil {
			return p, err
		}
		return p.Masked(), nil
	}
	addr, err := netip.ParseAddr(v)
	if err != nil {
		return netip.Prefix{}, err
	}
	return netip.PrefixFrom(addr, addr.BitLen()), nil
}

func summarise(total int, rules []RuleResult) Summary {
	s := Summary{Rules: total, Exported: len(rules)}
	for _, r := range rules {
		if r.Eligible {
			s.Eligible++
		}
		switch r.Classification {
		case FabricEnforceable:
			s.FabricEnforceable++
		case FabricEnforceableDeny:
			s.FabricEnforceableDeny++
		case NGFWRequired:
			s.NGFWRequired++
		default:
			s.Unsupported++
		}
	}
	return s
}

func isAny(list []string) bool {
	return len(list) == 0 || (len(list) == 1 && list[0] == "any")
}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

func dedupe(list []string) []string {
	seen := map[string]bool{}
	out := make([]string, 0, len(list))
	for _, v := range list {
		if !seen[v] {
			seen[v] = true
			out = append(out, v)
		}
	}
	return out
}

// String is the one-line form used in logs.
func (r RuleResult) String() string {
	return fmt.Sprintf("%d %s %s %v", r.Position, r.Name, r.Classification, r.Reasons)
}
