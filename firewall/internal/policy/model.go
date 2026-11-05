// Package policy is firewall security policy discovery for the Firewall App:
// normalise one committed snapshot of a firewall's rulebase, map each address
// group to the GroupTag of the same name, classify each exported rule, and
// translate the eligible rules into one MicroSegmentationPolicy. A GroupTag
// the operator already made is used as is; otherwise the firewall's group
// becomes a derived GroupTag. Where a GroupTag attaches stays with the
// operator's AssociationPolicies, which this package only reads. Nothing here
// writes: the report carries the translation and the report config intent
// emits it.
//
// Everything after normalisation is vendor neutral. A vendor supplies a
// reader and normaliser that fill Snapshot, and a VendorProfile that says how
// its rules are scoped and marked for export.
package policy

import "net/netip"

// ExportTag is the only v1 selector, on every vendor. Rule names,
// descriptions and object prefixes never make a rule eligible.
const ExportTag = "eda-export-to-gbp"

// Export marker kinds: where a vendor carries ExportTag on a rule.
const (
	// MarkerRuleTag is a tag on the rule (Palo Alto).
	MarkerRuleTag = "rule-tag"
	// MarkerSectionLabel is the policy section label, global-label (FortiGate).
	// FortiOS 7 policies have no tags; the section keeps the exported rules
	// together and ordered.
	MarkerSectionLabel = "section-label"
)

// VendorProfile is what differs per firewall vendor before normalisation.
type VendorProfile struct {
	Vendor string `json:"vendor"`
	// ManagementMode is the API the collector reads, never a CLI.
	ManagementMode string `json:"managementMode"`
	// ScopeKind is vsys or vdom; DefaultScope applies when the source leaves scope empty.
	ScopeKind    string `json:"scopeKind"`
	DefaultScope string `json:"defaultScope"`
	ExportMarker string `json:"exportMarker"`
	// Identity is the firewall object whose name, unchanged, is a GroupTag
	// name: an address group, static or dynamic, named in lower case.
	Identity string `json:"identity"`
	// Reader is false until the vendor's policy reader ships.
	Reader bool `json:"reader"`
}

// Vendors are the supported profiles, keyed by Firewall spec.vendor.
var Vendors = map[string]VendorProfile{
	"paloalto": {Vendor: "paloalto", ManagementMode: "pan-os-xml-api-direct", ScopeKind: "vsys", DefaultScope: "vsys1",
		ExportMarker: MarkerRuleTag, Identity: "address-group", Reader: true},
	"fortinet": {Vendor: "fortinet", ManagementMode: "fortios-rest-api-direct", ScopeKind: "vdom", DefaultScope: "root",
		ExportMarker: MarkerSectionLabel, Identity: "address-group", Reader: false},
}

// ManagementMode is the Palo Alto mode, kept for callers that predate VendorProfile.
const ManagementMode = "pan-os-xml-api-direct"

// Generation states on a report. Only Enabled lets the report config intent
// emit the derived MicroSegmentationPolicy; every other state is a preview.
const (
	GenerationEnabled  = "Enabled"
	GenerationDisabled = "Disabled"
	GenerationRejected = "Rejected"
	GenerationBlocked  = "Blocked"
)

// Evaluator is part of the correlation ID, so a changed evaluator re-reports.
const Evaluator = "policy-eval/8"

// PolicyPrefix names the one MicroSegmentationPolicy per firewall.
const PolicyPrefix = "fw-"

// Profile is the built-in compatibility profile: exactly the match criteria
// a MicroSegmentationPolicy entry expresses one-for-one.
const Profile = "microseg-1to1/1"

var profileCapabilities = map[string]bool{
	"action.allow": true, "action.deny": true, "ipv4": true,
	"tcp.destinationPort": true, "tcp.destinationPortRange": true, "tcp.sourcePort": true,
	"udp.destinationPort": true, "udp.destinationPortRange": true, "udp.sourcePort": true,
}

// DerivedLabel marks the policy the report intent emits, with the firewall name.
const DerivedLabel = "firewall.eda.labs/firewall"

// Policy classifications.
const (
	FabricEnforceable     = "FABRIC_ENFORCEABLE"
	FabricEnforceableDeny = "FABRIC_ENFORCEABLE_DENY"
	NGFWRequired          = "NGFW_REQUIRED"
	Unsupported           = "UNSUPPORTED"
)

// Source health.
const (
	SourceOK          = "OK"
	SourceStale       = "STALE_SOURCE"
	SourceUnavailable = "UNAVAILABLE"
)

// Config is one Firewall's policy read: its name, vendor and vsys or VDOM.
// Everything else is discovered.
type Config struct {
	Firewall string
	// Vendor is the Firewall spec.vendor. Empty means paloalto.
	Vendor string
	// Scope is the vsys or VDOM. Empty means the vendor's DefaultScope.
	Scope string
}

// binding is one firewall address group that an exported rule names, and
// the GroupTag of the same name.
type binding struct {
	AddressGroup string
	GroupTag     string
	// TagSource is who makes the GroupTag: TagOperator, TagDerived, or
	// TagClaimedBy plus the firewall that derives it.
	TagSource string
	// Targets are the AssociationPolicy targets of the GroupTag, as
	// Attachments keys.
	Targets []string
}

// EDAView is what the resolver reads from EDA in the firewall's namespace.
// GroupTags and AssociationPolicies are the operator's; derived GroupTags are
// not among them.
type EDAView struct {
	VirtualNetworks   map[string]bool
	Subnets           []Subnet
	GroupTags         map[string]bool
	GroupTagsReadable bool
	// ClaimedTags are GroupTags another firewall in the namespace already
	// derives, by tag name. This firewall uses them and does not derive them.
	ClaimedTags map[string]string
	// TagTargets maps a GroupTag to the targets its AssociationPolicies
	// name, as Attachments keys ("vlan/<name>", "bridgeinterface/<name>",
	// "irbinterface/<name>", "routedinterface/<name>").
	TagTargets map[string][]string
	// TagSelectors are GroupTags associated by label selector, which the
	// resolver cannot expand.
	TagSelectors map[string]bool
	// Attachments maps every VLAN, bridge interface, IRB interface and
	// routed interface to its virtual network and bridge domain.
	Attachments map[string]Attachment
	// Routers lists the routers of each virtual network with their type,
	// Simple or EVPNVXLAN.
	Routers map[string][]Router
	// Hops are this firewall's interfaces attached to the fabric, the next
	// hops steering sends traffic to.
	Hops []Hop
}

// Hop is one firewall interface address on a fabric routed interface.
type Hop struct {
	Interface string
	Node      string
	Address   netip.Addr
}

// Router is one router of a virtual network.
type Router struct {
	Name string
	Type string
}

// RouterTypeEVPN is the only router type the Microsegmentation App can put
// group-based policy on: it lives under the VRF's bgp-evpn instance.
const RouterTypeEVPN = "EVPNVXLAN"

// Attachment is one VLAN, bridge interface, IRB interface or routed
// interface of a virtual network. A routed interface has no bridge domain.
type Attachment struct {
	VirtualNetwork string
	BridgeDomain   string
}

// Subnet is one IRB or routed-interface prefix of a virtual network. An IRB
// subnet has a BridgeDomain; a routed one names its Attachments key.
type Subnet struct {
	VirtualNetwork string
	BridgeDomain   string
	Attachment     string
	Prefix         netip.Prefix
	// Gateway is the IRB or routed interface that routes the subnet,
	// "irbinterface/<name>" or "routedinterface/<name>", on Router.
	Gateway string
	Router  string
}

// GroupTag sources on a group.
const (
	TagOperator  = "operator"
	TagDerived   = "derived"
	TagClaimedBy = "firewall:"
)

// Derived is the translation of one firewall: the GroupTags its address
// groups become and one MicroSegmentationPolicy over them. The report config
// intent emits it unchanged.
type Derived struct {
	Profile string `json:"profile"`
	Hash    string `json:"hash"`
	// Blockers are fabric prerequisites the translation cannot meet. With
	// any, the collector holds generation at Blocked.
	Blockers  []string          `json:"blockers,omitempty"`
	GroupTags []DerivedGroupTag `json:"groupTags,omitempty"`
	Policy    DerivedPolicy     `json:"policy"`
	// Steering is one row per source and destination pair of a rule tagged
	// SteerTag. The report config intent sends the STEERED rows through the
	// firewall.
	Steering []SteerEntry `json:"steering,omitempty"`
}

// SteerTag on an enabled rule sends the traffic between its source and
// destination through the firewall, both directions (WATCH).
const SteerTag = "eda-watch"

// Steering states. ARMED is a rule whose dynamic group has no members yet.
const (
	Steered = "STEERED"
	Refused = "REFUSED"
	Armed   = "ARMED"
)

// SteerEntry is one source and destination pair of a SteerTag rule. A
// STEERED row has both sides on one router and the firewall interface on that
// router as next hop. Warnings say where the firewall's rules let steered
// traffic through that the fabric policy would not.
type SteerEntry struct {
	Rule        string    `json:"rule"`
	RuleID      string    `json:"ruleId"`
	State       string    `json:"state"`
	Router      string    `json:"router,omitempty"`
	NextHop     string    `json:"nextHop,omitempty"`
	HopNode     string    `json:"hopNode,omitempty"`
	Source      SteerSide `json:"source"`
	Destination SteerSide `json:"destination"`
	Reasons     []string  `json:"reasons,omitempty"`
	Warnings    []string  `json:"warnings,omitempty"`
}

// SteerSide is a whole fabric subnet, or a host or range inside the fabric
// subnet Subnet, and the IRB or routed interface that routes it.
type SteerSide struct {
	Prefix         string `json:"prefix,omitempty"`
	Subnet         string `json:"subnet,omitempty"`
	VirtualNetwork string `json:"virtualNetwork,omitempty"`
	Gateway        string `json:"gateway,omitempty"`
}

// DerivedGroupTag is a GroupTag made from a firewall address group that has
// no operator GroupTag of the same name.
type DerivedGroupTag struct {
	Name         string `json:"name"`
	AddressGroup string `json:"addressGroup"`
}

// DerivedPolicy is one MicroSegmentationPolicy with entries in rule order.
type DerivedPolicy struct {
	Name            string         `json:"name"`
	VirtualNetworks []string       `json:"virtualNetworks"`
	Entries         []DerivedEntry `json:"entries"`
}

// DerivedEntry is one MicroSegmentationPolicy entry. Protocol empty matches
// every IPv4 protocol.
type DerivedEntry struct {
	Rule                  string `json:"rule"`
	RuleID                string `json:"ruleId"`
	Description           string `json:"description"`
	SourceGroupTag        string `json:"sourceGroupTag"`
	DestinationGroupTag   string `json:"destinationGroupTag"`
	Protocol              string `json:"protocol,omitempty"`
	DestinationPortNumber int    `json:"destinationPortNumber,omitempty"`
	DestinationPortRange  string `json:"destinationPortRange,omitempty"`
	SourcePortNumber      int    `json:"sourcePortNumber,omitempty"`
	SourcePortRange       string `json:"sourcePortRange,omitempty"`
	Forward               string `json:"forward"`
	// Bidirectional also matches the reverse direction. Set for Accept, so
	// return traffic passes as on a stateful firewall; never for Drop, which
	// the firewall applies one way only.
	Bidirectional bool `json:"bidirectional"`
}

// Snapshot is one normalised read of the committed source.
type Snapshot struct {
	PolicyRevision            string                  `json:"policyRevision"`
	ObjectRevision            string                  `json:"objectRevision"`
	MembershipObservationID   string                  `json:"membershipObservationId"`
	Complete                  bool                    `json:"complete"`
	RulesComplete             bool                    `json:"rulesComplete"`
	ReferencedObjectsComplete bool                    `json:"referencedObjectsComplete"`
	EffectiveOrderComplete    bool                    `json:"effectiveOrderComplete"`
	MembershipReadComplete    bool                    `json:"membershipReadComplete"`
	SourceHash                string                  `json:"sourceHash"`
	NormalisedHash            string                  `json:"normalisedHash"`
	Problems                  []string                `json:"problems,omitempty"`
	Rules                     []Rule                  `json:"-"`
	Addresses                 map[string]Address      `json:"-"`
	Groups                    map[string]AddressGroup `json:"-"`
	Services                  map[string]Service      `json:"-"`
	ServiceGroups             map[string][]string     `json:"-"`
	Tags                      map[string]bool         `json:"-"`
	Registered                map[string][]string     `json:"-"`
}

// Rule is one security rule in rulebase order.
type Rule struct {
	ID             string
	Name           string
	Position       int
	From           []string
	To             []string
	Source         []string
	Destination    []string
	SourceUser     []string
	Category       []string
	Application    []string
	Service        []string
	SourceHIP      []string
	DestinationHIP []string
	Tags           []string
	// Section is the policy section label (FortiGate global-label).
	Section           string
	Action            string
	Disabled          bool
	NegateSource      bool
	NegateDestination bool
	Schedule          string
	RuleType          string
	Profiles          bool
	Extra             []string
}

// Address is an address object. Kind is ip-netmask, ip-range, fqdn or ip-wildcard.
type Address struct {
	Name  string
	Kind  string
	Value string
	Tags  []string
}

// AddressGroup is a static or dynamic group. Members is the runtime
// membership the firewall resolved for a dynamic group.
type AddressGroup struct {
	Name    string
	Dynamic bool
	Filter  string
	Static  []string
	Members []Member
}

// Member is one runtime member: an address object or a registered IP.
type Member struct {
	Name string
	Type string
}

// Service is one TCP, UDP or SCTP service object.
type Service struct {
	Name        string
	Protocol    string
	Ports       string
	SourcePorts string
}

// Report is the FirewallPolicyReport spec.
type Report struct {
	Firewall       string `json:"firewall"`
	Vendor         string `json:"vendor"`
	ManagementMode string `json:"managementMode"`
	// ManagementScope is the vsys (Palo Alto) or VDOM (FortiGate) read.
	ManagementScope string `json:"managementScope"`
	// VirtualNetworks are where the AssociationPolicies attach the GroupTags
	// the translation uses, or for a GroupTag not attached yet, the virtual
	// networks of its subnets.
	VirtualNetworks []string `json:"virtualNetworks,omitempty"`
	ExportTag       string   `json:"exportTag"`
	ExportMarker    string   `json:"exportMarker"`
	// Generation is Enabled when the Firewall allows policy generation,
	// Disabled when it does not, Blocked by a fabric prerequisite, Rejected
	// when EDA refused the policy. The config intent emits only when Enabled.
	Generation           string        `json:"generation,omitempty"`
	GenerationRejectedAt string        `json:"generationRejectedAt,omitempty"`
	CompatibilityProfile string        `json:"compatibilityProfile"`
	SourceHealth         string        `json:"sourceHealth"`
	Message              string        `json:"message,omitempty"`
	CorrelationID        string        `json:"correlationId,omitempty"`
	CapturedAt           string        `json:"capturedAt,omitempty"`
	LastSuccessfulRev    string        `json:"lastSuccessfulRevision,omitempty"`
	Snapshot             Snapshot      `json:"snapshot"`
	Reasons              []string      `json:"reasons,omitempty"`
	Summary              Summary       `json:"summary"`
	Groups               []GroupResult `json:"groups,omitempty"`
	Rules                []RuleResult  `json:"rules,omitempty"`
	Derived              *Derived      `json:"derived,omitempty"`
}

// Summary counts the rulebase and each classification of exported rules.
type Summary struct {
	Rules                 int `json:"rules"`
	Exported              int `json:"exported"`
	Eligible              int `json:"eligible"`
	FabricEnforceable     int `json:"fabricEnforceable"`
	FabricEnforceableDeny int `json:"fabricEnforceableDeny"`
	NGFWRequired          int `json:"ngfwRequired"`
	Unsupported           int `json:"unsupported"`
	// Steered counts the STEERED pairs of rules tagged SteerTag.
	Steered int `json:"steered"`
}

// GroupResult is one address group an exported rule names, after the
// GroupTag lookup and the membership checks.
type GroupResult struct {
	AddressGroup    string         `json:"addressGroup"`
	GroupTag        string         `json:"groupTag"`
	TagSource       string         `json:"tagSource,omitempty"`
	Dynamic         bool           `json:"dynamic"`
	Filter          string         `json:"filter,omitempty"`
	State           string         `json:"state"`
	VirtualNetworks []string       `json:"virtualNetworks,omitempty"`
	Members         []MemberResult `json:"members,omitempty"`
	Reasons         []string       `json:"reasons,omitempty"`
}

// MemberResult is one runtime member and the virtual networks whose IRB
// subnets contain it.
type MemberResult struct {
	Name            string   `json:"name"`
	Type            string   `json:"type"`
	Address         string   `json:"address,omitempty"`
	VirtualNetworks []string `json:"virtualNetworks,omitempty"`
	State           string   `json:"state"`
}

// RuleResult is one exported rule after evaluation.
type RuleResult struct {
	ID                    string   `json:"id"`
	Name                  string   `json:"name"`
	Position              int      `json:"position"`
	Enabled               bool     `json:"enabled"`
	Action                string   `json:"action"`
	From                  []string `json:"from,omitempty"`
	To                    []string `json:"to,omitempty"`
	Source                []string `json:"source,omitempty"`
	Destination           []string `json:"destination,omitempty"`
	Applications          []string `json:"applications,omitempty"`
	Services              []string `json:"services,omitempty"`
	Eligible              bool     `json:"eligible"`
	Classification        string   `json:"classification"`
	Candidate             string   `json:"candidate,omitempty"`
	InspectionRequirement string   `json:"inspectionRequirement"`
	TranslationState      string   `json:"translationState"`
	PathRequirement       bool     `json:"pathRequirement"`
	PathState             string   `json:"pathState"`
	BypassAuthorisation   string   `json:"bypassAuthorisation"`
	Requires              []string `json:"requires,omitempty"`
	Reasons               []string `json:"reasons,omitempty"`
	DerivedEntries        int      `json:"derivedEntries,omitempty"`
}
