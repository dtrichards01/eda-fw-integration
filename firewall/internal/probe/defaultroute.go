package probe

import (
	"context"
	"encoding/xml"
	"net/http"
	"sort"
	"strconv"
	"strings"
)

// Default Route modes on a Firewall Interface.
const (
	DefaultFabricStatic = "FabricStatic"
	DefaultFirewallBGP  = "FirewallBGP"
)

// Default Route outcomes shown on the Firewall Interface.
const (
	DefaultConfigured = "Configured"
	DefaultAdvertised = "Advertised"
	DefaultPending    = "Pending"
	DefaultWarning    = "Warning"
	DefaultBlocked    = "Blocked"
)

// DefaultName is every firewall object the app writes for a firewall-originated
// default: the static route, redistribution profile and rule, peer group, and
// the export rules that keep the default on that peer group.
const DefaultName = "eda-default"

// DefaultNIC is one Firewall Interface with a Default Route mode.
type DefaultNIC struct {
	CRName  string
	Mode    string
	Tenant  string
	// Interface is the pushed firewall interface, for example ethernet1/1.
	Interface   string
	LocalPrefix string
	// Gateway is the fabric BGP peer address, LocalAS the fabric AS.
	Gateway string
	LocalAS int
	NextHop string
}

// DefaultResult is the outcome for one interface. Detail starts with a reason code.
type DefaultResult struct {
	State  string
	Detail string
}

// managementAccess is what makes an interface a management interface. Ping is not.
var managementAccess = []string{"https", "http", "ssh", "telnet", "snmp", "fgfm"}

// Defaults checks each interface's routing context and, when write is set,
// makes a Palo Alto advertise the default for FirewallBGP. A FortiGate is
// only read: its default route is never written. sessions are every live
// BGP session, so a peer leaving the default group goes back to the shared
// one instead of being deleted.
func Defaults(ctx context.Context, target Target, nics []DefaultNIC, sessions []DefaultNIC, write bool) map[string]DefaultResult {
	out := map[string]DefaultResult{}
	if target.Username == "" || target.Password == "" {
		for _, nic := range nics {
			out[nic.CRName] = DefaultResult{DefaultPending, "NO_CREDENTIALS: API credentials required"}
		}
		return out
	}
	if len(nics) == 0 && target.Vendor != "paloalto" {
		return out
	}
	client, err := apiClient(target)
	if err != nil {
		return failAll(nics, err)
	}
	switch target.Vendor {
	case "paloalto":
		return panDefaults(ctx, client, target, nics, sessions, write)
	case "fortinet":
		return fgDefaults(ctx, client, target, nics)
	}
	return out
}

func failAll(nics []DefaultNIC, err error) map[string]DefaultResult {
	out := map[string]DefaultResult{}
	for _, nic := range nics {
		out[nic.CRName] = DefaultResult{DefaultPending, "API_ERROR: " + err.Error()}
	}
	return out
}

func hasManagement(access string) []string {
	var found []string
	for _, word := range strings.Fields(access) {
		for _, m := range managementAccess {
			if word == m {
				found = append(found, word)
			}
		}
	}
	return found
}

// fgDefaults reads the FortiGate routing context. A VDOM that is the
// management VDOM, or holds an interface with management access, shares its
// routing table with management, so FirewallBGP is Blocked there.
func fgDefaults(ctx context.Context, client *http.Client, target Target, nics []DefaultNIC) map[string]DefaultResult {
	out := map[string]DefaultResult{}
	token, err := fgLogin(ctx, client, target)
	if err != nil {
		return failAll(nics, err)
	}
	global, err := fgGet(ctx, client, target, token, "/api/v2/cmdb/system/global")
	if err != nil {
		return failAll(nics, err)
	}
	managementVDOM := firstString(fgResults(global), "management-vdom")
	if managementVDOM == "" {
		managementVDOM = "root"
	}
	ifBody, err := fgGet(ctx, client, target, token, "/api/v2/cmdb/system/interface")
	if err != nil {
		return failAll(nics, err)
	}
	access := map[string]string{}
	mgmtIn := map[string][]string{}
	for _, row := range fgRows(ifBody) {
		name, vdom := firstString(row, "name"), firstString(row, "vdom")
		access[name] = firstString(row, "allowaccess")
		if found := hasManagement(access[name]); len(found) > 0 {
			mgmtIn[vdom] = append(mgmtIn[vdom], name+" ("+strings.Join(found, ",")+")")
		}
	}
	for _, nic := range nics {
		vdom := fgVdom(nic.Tenant)
		switch nic.Mode {
		case DefaultFirewallBGP:
			out[nic.CRName] = fgBGPDefault(vdom, managementVDOM, mgmtIn[vdom])
		case DefaultFabricStatic:
			out[nic.CRName] = fgStaticDefault(ctx, client, target, token, vdom, access)
		}
	}
	return out
}

func fgBGPDefault(vdom, managementVDOM string, mgmt []string) DefaultResult {
	if vdom == managementVDOM {
		return DefaultResult{DefaultBlocked, "MANAGEMENT_VDOM: VDOM " + vdom + " is the management VDOM, so its default route is the management path. " +
			"Put this interface in a data VDOM to advertise a default from the FortiGate; use FabricStatic until then"}
	}
	if len(mgmt) > 0 {
		return DefaultResult{DefaultBlocked, "MANAGEMENT_IN_VDOM: VDOM " + vdom + " has management access on " + strings.Join(mgmt, ", ")}
	}
	return DefaultResult{DefaultBlocked, "FORTIGATE_BGP_DEFAULT_NOT_BUILT: VDOM " + vdom + " is a data VDOM, but this release writes no FortiGate default route"}
}

// fgStaticDefault warns when the FortiGate sends what the fabric hands it
// through a management interface.
func fgStaticDefault(ctx context.Context, client *http.Client, target Target, token, vdom string, access map[string]string) DefaultResult {
	body, err := fgGet(ctx, client, target, token, "/api/v2/monitor/router/ipv4?"+fgVdomQuery(vdom))
	if err != nil {
		return DefaultResult{DefaultConfigured, "ROUTE_READ_FAILED: the FortiGate route table was not read: " + err.Error()}
	}
	for _, row := range fgRows(body) {
		if firstString(row, "ip_mask") != "0.0.0.0/0" {
			continue
		}
		exit := firstString(row, "interface")
		if found := hasManagement(access[exit]); len(found) > 0 {
			return DefaultResult{DefaultWarning, "DEFAULT_EXITS_VIA_MANAGEMENT: VDOM " + vdom + " sends its default out " + exit +
				", which allows " + strings.Join(found, ",") + ". Traffic the fabric sends here leaves through the management path"}
		}
		return DefaultResult{DefaultConfigured, "VDOM " + vdom + " forwards it out " + exit}
	}
	return DefaultResult{DefaultConfigured, "NO_FIREWALL_DEFAULT: VDOM " + vdom + " has no default route, so it drops traffic with no more specific route"}
}

// panVR is the virtual router every Palo Alto NIC of this app joins.
const panVR = panRoot + "/network/virtual-router/entry[@name='default']"

// panDefaults works on vsys1 and virtual router default, where the app
// writes BGP. The Palo Alto management port is out of band, so the virtual
// router only shares management when a data interface in it allows a
// management service.
func panDefaults(ctx context.Context, client *http.Client, target Target, nics []DefaultNIC, sessions []DefaultNIC, write bool) map[string]DefaultResult {
	out := map[string]DefaultResult{}
	key, err := panKey(ctx, client, target)
	if err != nil {
		return failAll(nics, err)
	}
	vrBody, err := panConfig(ctx, client, target, key, "get", panVR, "")
	if err != nil {
		return failAll(nics, err)
	}
	blocked := ""
	if len(nics) > 0 {
		blocked, err = panManagementInVR(ctx, client, target, key, vrBody)
		if err != nil {
			return failAll(nics, err)
		}
	}
	var want *DefaultNIC
	sorted := append([]DefaultNIC{}, nics...)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i].CRName < sorted[j].CRName })
	for i := range sorted {
		nic := &sorted[i]
		if nic.Mode != DefaultFirewallBGP {
			continue
		}
		switch {
		case panVsys(nic.Tenant) != "vsys1":
			out[nic.CRName] = DefaultResult{DefaultBlocked, "TENANT_NOT_SUPPORTED: only vsys1 and virtual router default"}
		case blocked != "":
			out[nic.CRName] = DefaultResult{DefaultBlocked, blocked}
		case want != nil:
			out[nic.CRName] = DefaultResult{DefaultBlocked, "ONE_DEFAULT_PER_FIREWALL: " + want.CRName + " already advertises the firewall default"}
		default:
			want = nic
		}
	}
	if write && (want != nil || panHasDefaultObjects(vrBody)) {
		if err := panConvergeDefault(ctx, client, target, key, vrBody, want, sessions); err != nil && want != nil {
			out[want.CRName] = DefaultResult{DefaultPending, "WRITE_FAILED: " + err.Error()}
			want = nil
		}
	}
	routes, _ := panOp(ctx, client, target, key, "<show><routing><route></route></routing></show>")
	hasDefault := panActiveDefault(routes)
	for _, nic := range nics {
		if nic.Mode == DefaultFabricStatic {
			if hasDefault {
				out[nic.CRName] = DefaultResult{DefaultConfigured, "the firewall forwards it on its own default route"}
			} else {
				out[nic.CRName] = DefaultResult{DefaultConfigured, "NO_FIREWALL_DEFAULT: the firewall has no default route, so it drops traffic with no more specific route"}
			}
		}
	}
	if want == nil {
		return out
	}
	peer := panPeerName(*want)
	ribOut, _ := panOp(ctx, client, target, key, "<show><routing><protocol><bgp><rib-out></rib-out></bgp></protocol></routing></show>")
	switch {
	case panAdvertises(ribOut, peer, want.Gateway):
		out[want.CRName] = DefaultResult{DefaultAdvertised, "the firewall advertises 0.0.0.0/0 to " + want.Gateway + " only"}
	case want.NextHop == "" && !hasDefault:
		out[want.CRName] = DefaultResult{DefaultPending, "NO_FIREWALL_DEFAULT: set Firewall Next Hop, or add a static default on the firewall"}
	default:
		out[want.CRName] = DefaultResult{DefaultPending, "written; waiting for the commit and the BGP update to " + want.Gateway}
	}
	return out
}

func panPeerName(nic DefaultNIC) string {
	name := strings.ReplaceAll(nic.Interface, "/", "-")
	if name == "" {
		name = strings.ReplaceAll(nic.Gateway, ".", "-")
	}
	return name
}

// panManagementInVR names the virtual router interfaces whose management
// profile allows more than ping.
func panManagementInVR(ctx context.Context, client *http.Client, target Target, key, vrBody string) (string, error) {
	profiles, err := panConfig(ctx, client, target, key, "get", panRoot+"/network/profiles/interface-management-profile", "")
	if err != nil {
		return "", err
	}
	mgmt := panManagementProfiles(profiles)
	if len(mgmt) == 0 {
		return "", nil
	}
	ifaces, err := panConfig(ctx, client, target, key, "get", panRoot+"/network/interface", "")
	if err != nil {
		return "", err
	}
	used := panInterfaceProfiles(ifaces)
	var hits []string
	for _, member := range panVRMembers(vrBody) {
		if services, ok := mgmt[used[member]]; ok {
			hits = append(hits, member+" ("+used[member]+": "+strings.Join(services, ",")+")")
		}
	}
	if len(hits) == 0 {
		return "", nil
	}
	return "MANAGEMENT_IN_VIRTUAL_ROUTER: " + strings.Join(hits, ", "), nil
}

var panManagementServices = []string{"https", "http", "ssh", "telnet", "snmp", "response-pages", "userid-service"}

// panManagementProfiles maps each interface management profile that allows a
// management service to those services.
func panManagementProfiles(body string) map[string][]string {
	out := map[string][]string{}
	dec := xml.NewDecoder(strings.NewReader(body))
	profile, field := "", ""
	for {
		tok, err := dec.Token()
		if err != nil {
			return out
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == "entry" {
				profile = attr(t, "name")
			}
			field = t.Name.Local
		case xml.CharData:
			if profile == "" || strings.TrimSpace(string(t)) != "yes" {
				continue
			}
			for _, s := range panManagementServices {
				if field == s {
					out[profile] = append(out[profile], s)
				}
			}
		case xml.EndElement:
			field = ""
		}
	}
}

// panInterfaceProfiles maps each interface or subinterface to its management profile.
func panInterfaceProfiles(body string) map[string]string {
	out := map[string]string{}
	dec := xml.NewDecoder(strings.NewReader(body))
	var names []string
	field := ""
	for {
		tok, err := dec.Token()
		if err != nil {
			return out
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == "entry" {
				names = append(names, attr(t, "name"))
			}
			field = t.Name.Local
		case xml.CharData:
			if field == "interface-management-profile" && len(names) > 0 {
				out[names[len(names)-1]] = strings.TrimSpace(string(t))
			}
		case xml.EndElement:
			if t.Name.Local == "entry" && len(names) > 0 {
				names = names[:len(names)-1]
			}
			field = ""
		}
	}
}

// panVRMembers is the interface members of the virtual router.
func panVRMembers(body string) []string {
	var out []string
	dec := xml.NewDecoder(strings.NewReader(body))
	var stack []string
	for {
		tok, err := dec.Token()
		if err != nil {
			return out
		}
		switch t := tok.(type) {
		case xml.StartElement:
			stack = append(stack, t.Name.Local)
		case xml.CharData:
			n := len(stack)
			if n >= 2 && stack[n-1] == "member" && stack[n-2] == "interface" {
				if text := strings.TrimSpace(string(t)); text != "" {
					out = append(out, text)
				}
			}
		case xml.EndElement:
			if len(stack) > 0 {
				stack = stack[:len(stack)-1]
			}
		}
	}
}

func attr(t xml.StartElement, name string) string {
	for _, a := range t.Attr {
		if a.Name.Local == name {
			return a.Value
		}
	}
	return ""
}

func panHasDefaultObjects(vrBody string) bool {
	return strings.Contains(vrBody, `name="`+DefaultName+`"`)
}

// panActiveDefault is true when the route table has an active 0.0.0.0/0.
func panActiveDefault(body string) bool {
	for _, entry := range xmlEntries(body) {
		if xmlText(entry, "destination") == "0.0.0.0/0" && strings.Contains(xmlText(entry, "flags"), "A") {
			return true
		}
	}
	return false
}

// panAdvertises is true when BGP rib-out sends 0.0.0.0/0 to the peer.
func panAdvertises(body, peer, gateway string) bool {
	for _, entry := range xmlEntries(body) {
		if !strings.Contains(entry, ">0.0.0.0/0<") {
			continue
		}
		if strings.Contains(entry, ">"+peer+"<") || (gateway != "" && strings.Contains(entry, ">"+gateway+"<")) {
			return true
		}
	}
	return false
}

// xmlEntries splits a flat op result into its entry elements.
func xmlEntries(body string) []string {
	var out []string
	rest := body
	for {
		start := strings.Index(rest, "<entry")
		if start < 0 {
			return out
		}
		end := strings.Index(rest[start:], "</entry>")
		if end < 0 {
			return out
		}
		out = append(out, rest[start:start+end+len("</entry>")])
		rest = rest[start+end+len("</entry>"):]
	}
}

// panGroupPeers maps each BGP peer group to its peer entry names.
func panGroupPeers(vrBody string) map[string][]string {
	out := map[string][]string{}
	dec := xml.NewDecoder(strings.NewReader(vrBody))
	var stack []string
	var names []string
	for {
		tok, err := dec.Token()
		if err != nil {
			return out
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == "entry" {
				names = append(names, attr(t, "name"))
				n := len(stack)
				// peer-group/entry[group]/peer/entry[peer]
				if n >= 3 && stack[n-1] == "peer" && stack[n-3] == "peer-group" && len(names) >= 2 {
					group := names[len(names)-2]
					out[group] = append(out[group], names[len(names)-1])
				}
			}
			stack = append(stack, t.Name.Local)
		case xml.EndElement:
			if t.Name.Local == "entry" && len(names) > 0 {
				names = names[:len(names)-1]
			}
			if len(stack) > 0 {
				stack = stack[:len(stack)-1]
			}
		}
	}
}

// section is the first <tag>...</tag> in body, or "".
func section(body, tag string) string {
	start := strings.Index(body, "<"+tag+">")
	if start < 0 {
		return ""
	}
	end := strings.Index(body[start:], "</"+tag+">")
	if end < 0 {
		return ""
	}
	return body[start : start+end]
}

func named(body, name string) bool {
	return strings.Contains(body, `name="`+name+`"`)
}

func contains(list []string, value string) bool {
	for _, v := range list {
		if v == value {
			return true
		}
	}
	return false
}

const panSharedGroup = "eda"

func panPeerElement(nic DefaultNIC) string {
	return "<enable>yes</enable><peer-as>" + strconv.Itoa(nic.LocalAS) + "</peer-as>" +
		"<peer-address><ip>" + nic.Gateway + "</ip></peer-address>" +
		"<local-address><interface>" + nic.Interface + "</interface><ip>" + nic.LocalPrefix + "</ip></local-address>"
}

// panConvergeDefault makes the Palo Alto match want: with want set, a static
// default (when NextHop is set) redistributed into BGP, and that interface's
// peer alone in peer group eda-default, so export rules can keep the default
// off peer group eda. With want nil, every eda-default object is removed and
// the peers go back to eda.
func panConvergeDefault(ctx context.Context, client *http.Client, target Target, key, vrBody string, want *DefaultNIC, sessions []DefaultNIC) error {
	if panCommitQueued(ctx, client, target, key) {
		return ErrCommitQueued
	}
	bgp := panVR + "/protocol/bgp"
	groups := panGroupPeers(vrBody)
	changed := false
	set := func(xpath, element string) error {
		changed = true
		_, err := panConfig(ctx, client, target, key, "set", xpath, element)
		return err
	}
	del := func(xpath string) error {
		changed = true
		return panDelete(ctx, client, target, key, xpath)
	}
	peerPath := func(group, peer string) string {
		return bgp + "/peer-group/entry[@name='" + group + "']/peer/entry[@name='" + peer + "']"
	}
	wantPeer := ""
	if want != nil {
		wantPeer = panPeerName(*want)
	}
	for _, peer := range groups[DefaultName] {
		if peer == wantPeer {
			continue
		}
		if err := del(peerPath(DefaultName, peer)); err != nil {
			return err
		}
		for _, s := range sessions {
			if panPeerName(s) == peer {
				if err := set(peerPath(panSharedGroup, peer), panPeerElement(s)); err != nil {
					return err
				}
			}
		}
	}
	if want == nil {
		for _, xpath := range []string{
			bgp + "/policy/export/rules/entry[@name='" + DefaultName + "-deny']",
			bgp + "/policy/export/rules/entry[@name='" + DefaultName + "-allow']",
			bgp + "/redist-rules/entry[@name='" + DefaultName + "']",
			bgp + "/allow-redist-default-route",
			bgp + "/peer-group/entry[@name='" + DefaultName + "']",
			panVR + "/protocol/redist-profile/entry[@name='" + DefaultName + "']",
			panVR + "/routing-table/ip/static-route/entry[@name='" + DefaultName + "']",
		} {
			if err := del(xpath); err != nil {
				return err
			}
		}
		return panCommitChanges(ctx, client, target, key, changed)
	}
	if want.NextHop != "" && !strings.Contains(section(vrBody, "static-route"), "<ip-address>"+want.NextHop+"</ip-address>") {
		err := set(panVR+"/routing-table/ip/static-route/entry[@name='"+DefaultName+"']",
			"<destination>0.0.0.0/0</destination><nexthop><ip-address>"+want.NextHop+"</ip-address></nexthop><metric>10</metric>")
		if err != nil {
			return err
		}
	}
	if !named(section(vrBody, "redist-profile"), DefaultName) {
		err := set(panVR+"/protocol/redist-profile/entry[@name='"+DefaultName+"']",
			"<priority>1</priority><filter><type><member>static</member></type><destination><member>0.0.0.0/0</member></destination></filter><action><redist/></action>")
		if err != nil {
			return err
		}
	}
	if !strings.Contains(vrBody, "<allow-redist-default-route>yes</allow-redist-default-route>") {
		if err := set(bgp, "<allow-redist-default-route>yes</allow-redist-default-route>"); err != nil {
			return err
		}
	}
	if !named(section(vrBody, "redist-rules"), DefaultName) {
		err := set(bgp+"/redist-rules/entry[@name='"+DefaultName+"']",
			"<address-family-identifier>ipv4</address-family-identifier><enable>yes</enable><set-origin>incomplete</set-origin>")
		if err != nil {
			return err
		}
	}
	if !contains(groups[DefaultName], wantPeer) {
		if err := set(bgp+"/peer-group/entry[@name='"+DefaultName+"']", "<type><ebgp><remove-private-as>no</remove-private-as></ebgp></type>"); err != nil {
			return err
		}
		if contains(groups[panSharedGroup], wantPeer) {
			if err := del(peerPath(panSharedGroup, wantPeer)); err != nil {
				return err
			}
		}
		if err := set(peerPath(DefaultName, wantPeer), panPeerElement(*want)); err != nil {
			return err
		}
	}
	if !named(section(vrBody, "export"), DefaultName+"-deny") {
		err := set(bgp+"/policy/export/rules/entry[@name='"+DefaultName+"-deny']",
			"<enable>yes</enable><used-by><member>"+panSharedGroup+"</member></used-by>"+
				"<match><address-prefix><entry name=\"0.0.0.0/0\"><exact>yes</exact></entry></address-prefix></match><action><deny/></action>")
		if err != nil {
			return err
		}
		err = set(bgp+"/policy/export/rules/entry[@name='"+DefaultName+"-allow']",
			"<enable>yes</enable><used-by><member>"+panSharedGroup+"</member><member>"+DefaultName+"</member></used-by>"+
				"<match><address-prefix><entry name=\"0.0.0.0/0\"><exact>no</exact></entry></address-prefix></match><action><allow/></action>")
		if err != nil {
			return err
		}
	}
	return panCommitChanges(ctx, client, target, key, changed)
}
