package status

import (
	"fmt"
	"net"
	"strings"
)

// InterfaceSpec is the desired NIC taken from a FirewallInterface CR.
type InterfaceSpec struct {
	CRName            string
	Name              string
	Side              string
	Address           string
	Vlan              int
	Zone              string
	AllowPing         bool
	Enabled           bool
	Node              string
	LeafInterface     string
	VirtualNetwork    string
	Attachment        string
	BGPMode           string
	LocalAS           int
	PeerAS            int
	PeerIP            string
	ConfigureFirewall bool
	Tenant            string
	Advanced          bool
	Families          []string
	VTEP              string
	Services          []Service
	// DefaultMode is spec.defaultRoute.mode; empty or None adds no default.
	DefaultMode    string
	DefaultNextHop string
	Deleting       bool
	Track             Track
}

// HasFamily reports whether an Advanced Networking NIC carries the family.
// Classic NICs carry ipv4-unicast only.
func (n InterfaceSpec) HasFamily(family string) bool {
	if !n.Advanced {
		return family == "ipv4-unicast"
	}
	if len(n.Families) == 0 {
		return family == "ipv4-unicast" || family == "evpn"
	}
	for _, f := range n.Families {
		if f == family {
			return true
		}
	}
	return false
}

// Service is one Advanced Networking service. The spec fields come from the
// FirewallInterface. VNI, EVI, and RouteTarget are read from the bridge domain.
type Service struct {
	Tenant         string
	VirtualNetwork string
	BridgeDomain   string
	ExpectedVNI    int
	Address        string
	AllowPing      bool
	VNI            int
	EVI            int
	RouteTarget    string
	Message        string
}

// Ready is true when the bridge domain supplied everything the push needs.
func (s Service) Ready() bool {
	return s.Message == "" && s.VNI > 0 && s.EVI > 0 && s.RouteTarget != ""
}

// ServiceInterface is the FortiGate VXLAN interface for a VNI.
func ServiceInterface(vni int) string {
	return fmt.Sprintf("vxlan%d", vni)
}

// Observation is one NIC read from the firewall API.
type Observation struct {
	Name    string
	Address string
	Oper    string
	Zone    string
}

// Probe is the result of one management poll.
type Probe struct {
	Reachable bool
	Attempted bool
	APIOk     bool
	Version   string
	Serial    string
	Model     string
	License   string
	Message   string
	Ifaces    []Observation
	BGP       []Session
	Events    []Event
	Tenants   []string
	Ports     []string
}

// Session is one BGP neighbor from the firewall API.
type Session struct {
	Neighbor string
	State    string
	Mode     string
}

// Event is one vendor log line from the last poll.
type Event struct {
	Time     string `json:"time,omitempty"`
	Severity string `json:"severity,omitempty"`
	Message  string `json:"message,omitempty"`
}

// FirewallStatus is written to Firewall.status.
type FirewallStatus struct {
	EndpointType     string       `json:"endpointType"`
	OperationalState string       `json:"operationalState"`
	Health           int          `json:"health"`
	HealthReason     string       `json:"healthReason,omitempty"`
	Reachable        bool         `json:"reachable"`
	Vendor           string       `json:"vendor,omitempty"`
	Version          string       `json:"version,omitempty"`
	Serial           string       `json:"serial,omitempty"`
	Model            string       `json:"model,omitempty"`
	License          string       `json:"license,omitempty"`
	LastChecked      string       `json:"lastChecked,omitempty"`
	Message          string       `json:"message,omitempty"`
	InterfaceCount   int          `json:"interfaceCount"`
	Tenants          []string     `json:"tenants,omitempty"`
	Ports            []string     `json:"-"`
	Collection       string       `json:"collection,omitempty"`
	Networking       []Networking `json:"networking,omitempty"`
	BGP              []BGPSession `json:"bgp,omitempty"`
	Events           []Event      `json:"events,omitempty"`
}

// BGPSession is written to Firewall.status.bgp.
type BGPSession struct {
	Neighbor string `json:"neighbor,omitempty"`
	State    string `json:"state,omitempty"`
	Mode     string `json:"mode,omitempty"`
}

// Networking is one row on the firewall endpoint.
type Networking struct {
	Name             string `json:"name"`
	Side             string `json:"side,omitempty"`
	Address          string `json:"address,omitempty"`
	ObservedAddress  string `json:"observedAddress,omitempty"`
	Zone             string `json:"zone,omitempty"`
	OperationalState string `json:"operationalState,omitempty"`
	Node             string `json:"node,omitempty"`
	Interface        string `json:"interface,omitempty"`
	VirtualNetwork   string `json:"virtualNetwork,omitempty"`
	Attachment       string `json:"attachment,omitempty"`
}

// InterfaceStatus is written to FirewallInterface.status.
type InterfaceStatus struct {
	OperationalState string          `json:"operationalState"`
	ObservedAddress  string          `json:"observedAddress,omitempty"`
	Zone             string          `json:"zone,omitempty"`
	AttachmentName   string          `json:"attachmentName,omitempty"`
	VirtualNetwork   string          `json:"virtualNetwork,omitempty"`
	Services         []ServiceStatus `json:"services,omitempty"`
	Message          string          `json:"message,omitempty"`
	// Whether the firewall runs this spec. See ConfigState.
	ConfigState        string `json:"configState,omitempty"`
	ConfigDetail       string `json:"configDetail,omitempty"`
	ObservedGeneration int64  `json:"observedGeneration,omitempty"`
	CommitJob          string `json:"commitJob,omitempty"`
	AppliedAt          string `json:"appliedAt,omitempty"`
	PendingSince       string `json:"pendingSince,omitempty"`
	// The Default Route outcome and why. Empty when the mode is None.
	DefaultRoute       string `json:"defaultRoute,omitempty"`
	DefaultRouteDetail string `json:"defaultRouteDetail,omitempty"`
}

// ServiceStatus is one Advanced Networking service on FirewallInterface.status.
type ServiceStatus struct {
	VirtualNetwork string `json:"virtualNetwork,omitempty"`
	BridgeDomain   string `json:"bridgeDomain,omitempty"`
	VNI            int    `json:"vni,omitempty"`
	EVI            int    `json:"evi,omitempty"`
	RouteTarget    string `json:"routeTarget,omitempty"`
	Interface      string `json:"interface,omitempty"`
	Message        string `json:"message,omitempty"`
}

// Build rolls a probe and the desired NICs into endpoint and per-interface status.
func Build(vendor string, checked string, nics []InterfaceSpec, probe Probe) (FirewallStatus, map[string]InterfaceStatus) {
	byName := map[string]Observation{}
	for _, obs := range probe.Ifaces {
		byName[obs.Name] = obs
	}

	rows := make([]Networking, 0, len(nics))
	perNIC := map[string]InterfaceStatus{}
	down := 0
	degraded := 0
	var issues []string
	for _, nic := range nics {
		obs, seen := byName[nic.Name]
		oper, msg := nicState(probe, nic, obs, seen)
		switch oper {
		case "Down":
			down++
		case "Degraded":
			degraded++
		}
		if oper != "Up" {
			issues = append(issues, nicIssue(nic.Name, oper, msg, seen))
		}
		zone := nic.Zone
		if obs.Zone != "" {
			zone = obs.Zone
		}
		row := Networking{
			Name:             nic.Name,
			Side:             nic.Side,
			Address:          nic.Address,
			ObservedAddress:  obs.Address,
			Zone:             zone,
			OperationalState: oper,
			Node:             nic.Node,
			Interface:        nic.LeafInterface,
			VirtualNetwork:   nic.VirtualNetwork,
			Attachment:       nic.Attachment,
		}
		rows = append(rows, row)
		perNIC[nic.CRName] = InterfaceStatus{
			OperationalState: oper,
			ObservedAddress:  obs.Address,
			Zone:             zone,
			AttachmentName:   nic.Attachment,
			VirtualNetwork:   nic.VirtualNetwork,
			Services:         serviceStatus(nic.Services, byName),
			Message:          msg,
		}
	}

	state, health, message := summarize(probe, len(nics), down, degraded)
	reason := ""
	switch {
	case health == 100:
	case health > 50:
		reason = strings.Join(issues, "; ")
	default:
		reason = message
	}
	if probe.Message != "" {
		message = probe.Message
	}
	fw := FirewallStatus{
		EndpointType:     "external-endpoint",
		OperationalState: state,
		Health:           health,
		HealthReason:     reason,
		Reachable:        probe.Reachable,
		Vendor:           vendor,
		Version:          probe.Version,
		Serial:           probe.Serial,
		Model:            probe.Model,
		License:          probe.License,
		LastChecked:      checked,
		Message:          message,
		InterfaceCount:   len(nics),
		Tenants:          probe.Tenants,
		Ports:            probe.Ports,
		Collection:       "poll",
		Networking:       rows,
		BGP:              bgpSessions(probe.BGP),
		Events:           probe.Events,
	}
	return fw, perNIC
}

func serviceStatus(services []Service, observed map[string]Observation) []ServiceStatus {
	if len(services) == 0 {
		return nil
	}
	out := make([]ServiceStatus, 0, len(services))
	for _, svc := range services {
		row := ServiceStatus{
			VirtualNetwork: svc.VirtualNetwork,
			BridgeDomain:   svc.BridgeDomain,
			VNI:            svc.VNI,
			EVI:            svc.EVI,
			RouteTarget:    svc.RouteTarget,
			Message:        svc.Message,
		}
		if svc.VNI > 0 {
			row.Interface = ServiceInterface(svc.VNI)
			if row.Message == "" {
				if obs, ok := observed[row.Interface]; ok && obs.Oper != "" {
					row.Message = "VXLAN interface " + strings.ToLower(obs.Oper)
				} else if ok {
					row.Message = "VXLAN interface present"
				} else {
					row.Message = "VXLAN interface not on the firewall"
				}
			}
		}
		out = append(out, row)
	}
	return out
}

func bgpSessions(in []Session) []BGPSession {
	if len(in) == 0 {
		return nil
	}
	out := make([]BGPSession, 0, len(in))
	for _, session := range in {
		out = append(out, BGPSession{
			Neighbor: session.Neighbor,
			State:    session.State,
			Mode:     session.Mode,
		})
	}
	return out
}

// nicState rolls the physical port together with the interface config.
// BGP is included only when the interface spec sets it. The result is Up
// when the port is up and that session is established.
func nicState(probe Probe, nic InterfaceSpec, obs Observation, seen bool) (string, string) {
	base := nicOper(probe, seen, obs)
	if !probe.Reachable {
		if !probe.Attempted {
			return base, "API credentials required"
		}
		return base, "API unreachable"
	}
	if probe.Attempted && !probe.APIOk {
		return base, "API login failed"
	}
	if base == "Unknown" || base == "Down" {
		return base, ""
	}
	if !nic.Enabled {
		return "Down", "disabled"
	}
	if !addressMatch(nic.Address, obs.Address) {
		return "Degraded", "address " + obs.Address
	}
	if nic.Zone != "" && obs.Zone != "" && nic.Zone != obs.Zone {
		return "Degraded", "zone " + obs.Zone
	}
	if nic.BGPMode != "" {
		if ok, detail := bgpEstablished(nic, probe.BGP); !ok {
			return "Degraded", detail
		}
		if base == "Up" {
			return "Up", "BGP established"
		}
	}
	return base, ""
}

// nicIssue is one entry of the health reason, such as "port2: BGP 10.21.0.254 Active".
func nicIssue(name, oper, msg string, seen bool) string {
	switch {
	case msg != "":
		return name + ": " + msg
	case !seen:
		return name + ": not in API response"
	default:
		return name + ": " + strings.ToLower(oper)
	}
}

// bgpEstablished matches sessions to the NIC subnet. The neighbor is the
// fabric address, so it has to sit in the interface prefix.
func bgpEstablished(nic InterfaceSpec, sessions []Session) (bool, string) {
	_, network, err := net.ParseCIDR(nic.Address)
	if err != nil {
		return false, "BGP not established"
	}
	matched := 0
	up := 0
	worst := ""
	for _, session := range sessions {
		if !network.Contains(hostIP(session.Neighbor)) {
			continue
		}
		matched++
		if sessionUp(session.State) {
			up++
			continue
		}
		if worst == "" {
			worst = strings.TrimSpace(session.Neighbor + " " + session.State)
		}
	}
	if matched == 0 || up != matched {
		if worst != "" {
			return false, "BGP " + worst
		}
		return false, "BGP not established"
	}
	return true, ""
}

func sessionUp(state string) bool {
	switch strings.ToLower(strings.TrimSpace(state)) {
	case "established", "up":
		return true
	default:
		return false
	}
}

func addressMatch(want, got string) bool {
	if want == "" || got == "" {
		return true
	}
	wIP, wNet, wErr := net.ParseCIDR(want)
	gIP, gNet, gErr := net.ParseCIDR(got)
	if wErr == nil && gErr == nil {
		return wIP.Equal(gIP) && wNet.String() == gNet.String()
	}
	return hostIP(want).Equal(hostIP(got))
}

func hostIP(value string) net.IP {
	host := value
	if i := strings.Index(value, "/"); i >= 0 {
		host = value[:i]
	}
	if i := strings.Index(host, ":"); i >= 0 && strings.Count(host, ":") == 1 {
		host = host[:i]
	}
	return net.ParseIP(strings.TrimSpace(host))
}

func nicOper(probe Probe, seen bool, obs Observation) string {
	if !probe.Reachable {
		if !probe.Attempted {
			return "Unknown"
		}
		return "Down"
	}
	if !seen {
		return "Unknown"
	}
	switch obs.Oper {
	case "up", "Up":
		return "Up"
	case "down", "Down":
		return "Down"
	default:
		if obs.Oper == "" {
			return "Unknown"
		}
		return obs.Oper
	}
}

func summarize(probe Probe, nics, down, degraded int) (string, int, string) {
	if !probe.Reachable && !probe.Attempted {
		return "Unknown", 0, "API credentials required"
	}
	if !probe.Reachable {
		return "Down", 0, "API unreachable"
	}
	if probe.Attempted && !probe.APIOk {
		return "Degraded", 40, "API login failed"
	}
	if !probe.APIOk {
		return "Degraded", 50, "API credentials required"
	}
	if down > 0 {
		return "Degraded", 70, fmt.Sprintf("API ok; %d of %d interfaces down", down, nics)
	}
	if degraded > 0 {
		return "Degraded", 80, fmt.Sprintf("API ok; %d of %d interfaces not up", degraded, nics)
	}
	return "Up", 100, fmt.Sprintf("API ok; %d interfaces", nics)
}
