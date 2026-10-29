package probe

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// errUnreachable means the vendor API did not answer.
var errUnreachable = errors.New("api unreachable")

// Target is one firewall management endpoint.
type Target struct {
	Vendor   string
	URL      string
	Username string
	Password string
	Insecure bool
}

// Result is what the vendor API returned. Passwords are never included.
type Result struct {
	Reachable bool
	Attempted bool
	APIOk     bool
	Version   string
	Serial    string
	Model     string
	License   string
	Message   string
	Ifaces    []Iface
	BGP       []Session
	Events    []Event
	Tenants   []string
	// Ports are the physical data ports a Firewall Interface can name.
	Ports []string
}

// Session is one BGP neighbor reported by the firewall.
type Session struct {
	Neighbor string
	State    string
	Mode     string
}

// eventRows is how many log rows to read so the five kept after filtering
// the collector's own logins still reach back past several polls.
const eventRows = "50"

// Event is one vendor log line from the last poll.
type Event struct {
	Time     string
	Severity string
	Message  string
}

// Iface is one NIC reported by the firewall.
type Iface struct {
	Name    string
	Address string
	Oper    string
	Zone    string
}

// Desired is one NIC to read or write through the vendor API.
type Desired struct {
	Name      string
	Address   string
	Zone      string
	AllowPing bool
	Enabled   bool
	Tenant    string
	Vlan      int
}

// Poll reads health and interfaces from the vendor API.
// A bare TLS connection is not a health check.
func Poll(ctx context.Context, target Target) (Result, error) {
	if _, err := managementURL(target.URL); err != nil {
		return Result{}, err
	}
	if target.Username == "" || target.Password == "" {
		return Result{Message: "API credentials required"}, nil
	}
	client, err := apiClient(target)
	if err != nil {
		return Result{}, err
	}
	result := Result{Attempted: true}
	switch target.Vendor {
	case "paloalto":
		return pollPaloAlto(ctx, client, target, result)
	case "fortinet":
		return pollFortiGate(ctx, client, target, result)
	default:
		result.Message = "unsupported vendor"
		return result, nil
	}
}

// SessionConfig is one BGP session from the EDA side of the attachment.
// LocalAS is the AS EDA advertises. PeerAS is the firewall tenant.
// Neighbor is the firewall NIC. Gateway is the fabric IRB the firewall peers with.
type SessionConfig struct {
	Mode        string
	LocalAS     int
	PeerAS      int
	Neighbor    string
	Gateway     string
	Interface   string
	LocalPrefix string
	Tenant      string
	// IPv4 activates ipv4-unicast on the neighbor. EVPN activates evpn.
	IPv4 bool
	EVPN bool
	// Advertise is a prefix the firewall originates in BGP, for example the
	// VTEP subnet of an Advanced Networking NIC. Empty advertises nothing.
	Advertise string
}

// ManagedNIC is one NIC this collector wrote to the firewall.
// A delete in EDA withdraws that same vendor, tenant, and neighbor.
type ManagedNIC struct {
	CRName    string `json:"cr"`
	Name      string `json:"name"`
	Address   string `json:"address,omitempty"`
	Zone      string `json:"zone,omitempty"`
	Tenant    string `json:"tenant,omitempty"`
	Configure bool   `json:"configure,omitempty"`
	Vlan      int    `json:"vlan,omitempty"`
	Mode      string `json:"mode,omitempty"`
	LocalAS   int    `json:"localAS,omitempty"`
	PeerAS    int    `json:"peerAS,omitempty"`
	Gateway   string `json:"gateway,omitempty"`
	EVPN      bool   `json:"evpn,omitempty"`
	Advertise string `json:"advertise,omitempty"`
	// VTEP is the loopback address written to VTEPLoopback for this NIC.
	VTEP string `json:"vtep,omitempty"`
	// Services are FortiGate VXLAN services written for this NIC.
	Services []ManagedService `json:"services,omitempty"`
	// StaleAddress and StaleGateway are what a live interface used before its
	// address or fabric peer changed. They are only set on withdraw items.
	StaleAddress string `json:"-"`
	StaleGateway string `json:"-"`
}

// ManagedService is one VXLAN interface and EVPN instance the collector wrote.
type ManagedService struct {
	VirtualNetwork string `json:"vnet,omitempty"`
	Interface      string `json:"interface"`
	EVI            int    `json:"evi"`
	Tenant         string `json:"tenant,omitempty"`
}

// ApplySessions pushes BGP only when the vendor API does not already have it.
// It does not originate a default route.
func ApplySessions(ctx context.Context, target Target, sessions []SessionConfig) error {
	if len(sessions) == 0 {
		return nil
	}
	if _, err := managementURL(target.URL); err != nil {
		return err
	}
	if target.Username == "" || target.Password == "" {
		return fmt.Errorf("API credentials required")
	}
	client, err := apiClient(target)
	if err != nil {
		return err
	}
	switch target.Vendor {
	case "paloalto":
		return applyPaloAltoSessions(ctx, client, target, ebgpOnly(sessions))
	case "fortinet":
		return applyFortiGateSessions(ctx, client, target, ebgpOnly(sessions))
	default:
		return fmt.Errorf("unsupported vendor %s", target.Vendor)
	}
}

// Withdraw removes NIC address, zone, and eBGP neighbor for interfaces
// deleted in EDA. It uses the firewall vendor and the tenant stored with the push.
func Withdraw(ctx context.Context, target Target, items []ManagedNIC) error {
	items = actionable(items)
	if len(items) == 0 {
		return nil
	}
	if _, err := managementURL(target.URL); err != nil {
		return err
	}
	if target.Username == "" || target.Password == "" {
		return fmt.Errorf("API credentials required")
	}
	client, err := apiClient(target)
	if err != nil {
		return err
	}
	switch target.Vendor {
	case "paloalto":
		return withdrawPaloAlto(ctx, client, target, items)
	case "fortinet":
		return withdrawFortiGate(ctx, client, target, items)
	default:
		return fmt.Errorf("unsupported vendor %s", target.Vendor)
	}
}

func actionable(items []ManagedNIC) []ManagedNIC {
	out := make([]ManagedNIC, 0, len(items))
	for _, item := range items {
		if item.Mode == "ebgp" && item.Gateway != "" {
			out = append(out, item)
			continue
		}
		if item.Configure && item.Name != "" && item.Name != "port1" {
			out = append(out, item)
			continue
		}
		if len(item.Services) > 0 || item.Advertise != "" || item.VTEP != "" || item.StaleAddress != "" || item.StaleGateway != "" {
			out = append(out, item)
		}
	}
	return out
}

func ebgpOnly(sessions []SessionConfig) []SessionConfig {
	return filterSessions(sessions, "ebgp")
}

func ibgpOnly(sessions []SessionConfig) []SessionConfig {
	return filterSessions(sessions, "ibgp")
}

// PushedName is the firewall object this NIC configures.
// A VLAN uses a subinterface name such as ethernet1/1.21 or port2.21.
func PushedName(name string, vlan int) string {
	if vlan < 1 || name == "" {
		return name
	}
	suffix := "." + strconv.Itoa(vlan)
	if strings.HasSuffix(name, suffix) {
		return name
	}
	return name + suffix
}

// ParentName is the physical port under a VLAN subinterface.
func ParentName(name string, vlan int) string {
	if vlan < 1 || name == "" {
		return name
	}
	suffix := "." + strconv.Itoa(vlan)
	if strings.HasSuffix(name, suffix) {
		return strings.TrimSuffix(name, suffix)
	}
	return name
}

// Gateway is the fabric address in the NIC subnet, and the firewall host.
// A /31 or /30 has one other host, which is the fabric. Larger subnets use
// .254, or .253 when the firewall is .254.
func Gateway(prefix string) (string, string, error) {
	ip, bits, ok := strings.Cut(prefix, "/")
	if !ok || bits == "" {
		return "", "", fmt.Errorf("address must be an IPv4 prefix")
	}
	parts := strings.Split(ip, ".")
	if len(parts) != 4 {
		return "", "", fmt.Errorf("address must be an IPv4 prefix")
	}
	host, err := strconv.Atoi(parts[3])
	if err != nil || host < 0 || host > 255 {
		return "", "", fmt.Errorf("address must be an IPv4 prefix")
	}
	length, err := strconv.Atoi(bits)
	if err != nil || length < 0 || length > 32 {
		return "", "", fmt.Errorf("address must be an IPv4 prefix")
	}
	switch length {
	case 31:
		parts[3] = strconv.Itoa(host ^ 1)
		return strings.Join(parts, "."), ip, nil
	case 30:
		switch host & 3 {
		case 1:
			parts[3] = strconv.Itoa(host + 1)
		case 2:
			parts[3] = strconv.Itoa(host - 1)
		default:
			return "", "", fmt.Errorf("%s is the network or broadcast address of its /30", ip)
		}
		return strings.Join(parts, "."), ip, nil
	case 32:
		return "", "", fmt.Errorf("a /32 has no fabric peer")
	}
	if host == 254 {
		parts[3] = "253"
	} else {
		parts[3] = "254"
	}
	return strings.Join(parts, "."), ip, nil
}

func filterSessions(sessions []SessionConfig, mode string) []SessionConfig {
	out := make([]SessionConfig, 0, len(sessions))
	for _, session := range sessions {
		if session.Mode == mode && session.Gateway != "" && session.LocalAS > 0 && session.PeerAS > 0 {
			out = append(out, session)
		}
	}
	return out
}

// Apply pushes NIC address, admin state, ping, and zone through the vendor API.
// It writes only when the API state differs from the desired NIC.
func Apply(ctx context.Context, target Target, nics []Desired) error {
	if len(nics) == 0 {
		return nil
	}
	if _, err := managementURL(target.URL); err != nil {
		return err
	}
	if target.Username == "" || target.Password == "" {
		return fmt.Errorf("API credentials required")
	}
	client, err := apiClient(target)
	if err != nil {
		return err
	}
	switch target.Vendor {
	case "paloalto":
		return applyPaloAlto(ctx, client, target, nics)
	case "fortinet":
		return applyFortiGate(ctx, client, target, nics)
	default:
		return fmt.Errorf("unsupported vendor %s", target.Vendor)
	}
}

func managementURL(raw string) (*url.URL, error) {
	u, err := url.Parse(raw)
	if err != nil || u.Hostname() == "" {
		if err == nil {
			err = fmt.Errorf("missing host")
		}
		return nil, fmt.Errorf("management url: %w", err)
	}
	if u.Scheme != "https" && u.Scheme != "http" {
		return nil, fmt.Errorf("management url: want http or https")
	}
	return u, nil
}

func apiClient(target Target) (*http.Client, error) {
	u, err := managementURL(target.URL)
	if err != nil {
		return nil, err
	}
	jar, err := cookiejar.New(nil)
	if err != nil {
		return nil, err
	}
	return &http.Client{
		Timeout: 20 * time.Second,
		Jar:     jar,
		Transport: &http.Transport{
			TLSClientConfig: &tls.Config{
				InsecureSkipVerify: target.Insecure,
				ServerName:         u.Hostname(),
			},
		},
	}, nil
}

func markAPIError(result Result, err error, login bool) Result {
	if errors.Is(err, errUnreachable) {
		result.Reachable = false
		result.Message = "API unreachable"
		return result
	}
	result.Reachable = true
	if login {
		result.Message = "API login failed"
		return result
	}
	result.Message = "API request failed"
	return result
}
