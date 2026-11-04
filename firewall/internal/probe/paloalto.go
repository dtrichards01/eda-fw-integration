package probe

import (
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

func pollPaloAlto(ctx context.Context, client *http.Client, target Target, result Result) (Result, error) {
	key, err := panKey(ctx, client, target)
	if err != nil {
		return markAPIError(result, err, true), nil
	}
	info, err := panOp(ctx, client, target, key, "<show><system><info></info></system></show>")
	if err != nil {
		return markAPIError(result, err, false), nil
	}
	result.Reachable = true
	result.APIOk = true
	result.Version = xmlText(info, "sw-version")
	result.Serial = xmlText(info, "serial")
	result.Model = xmlText(info, "model")
	result.License = "not-required"
	result.Message = "API ok"
	ifaces, err := panOp(ctx, client, target, key, "<show><interface>all</interface></show>")
	if err == nil {
		result.Ifaces = panInterfaces(ifaces)
		result.Ports = panPorts(result.Ifaces)
	}
	if bgp, err := panOp(ctx, client, target, key, "<show><routing><protocol><bgp><peer></peer></bgp></protocol></routing></show>"); err == nil {
		result.BGP = panBGP(bgp)
	}
	if events, err := panSystemLog(ctx, client, target, key); err == nil {
		result.Events = panEvents(events, target.Username)
	}
	if vsys, err := panConfig(ctx, client, target, key, "get", panRoot+"/vsys", ""); err == nil {
		result.Tenants = panTenants(vsys)
	}
	return result, nil
}

// panPorts keeps ethernet ports and drops subinterfaces such as ethernet1/1.21.
func panPorts(ifaces []Iface) []string {
	seen := map[string]bool{}
	var out []string
	for _, iface := range ifaces {
		name := iface.Name
		if !strings.HasPrefix(name, "ethernet") || strings.Contains(name, ".") || seen[name] {
			continue
		}
		seen[name] = true
		out = append(out, name)
	}
	return out
}

// panTenants returns the entry names directly under <vsys>.
func panTenants(body string) []string {
	decoder := xml.NewDecoder(strings.NewReader(body))
	var stack []string
	var out []string
	for {
		tok, err := decoder.Token()
		if err != nil {
			return out
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == "entry" && len(stack) > 0 && stack[len(stack)-1] == "vsys" {
				for _, attr := range t.Attr {
					if attr.Name.Local == "name" && attr.Value != "" {
						out = append(out, attr.Value)
					}
				}
			}
			stack = append(stack, t.Name.Local)
		case xml.EndElement:
			if len(stack) > 0 {
				stack = stack[:len(stack)-1]
			}
		}
	}
}

func panKey(ctx context.Context, client *http.Client, target Target) (string, error) {
	q := url.Values{}
	q.Set("type", "keygen")
	q.Set("user", target.Username)
	q.Set("password", target.Password)
	body, err := panGet(ctx, client, target.URL, q)
	if err != nil {
		return "", err
	}
	key := xmlText(body, "key")
	if key == "" || !panSuccess(body) {
		return "", fmt.Errorf("keygen failed")
	}
	return key, nil
}

func panOp(ctx context.Context, client *http.Client, target Target, key, cmd string) (string, error) {
	q := url.Values{}
	q.Set("type", "op")
	q.Set("cmd", cmd)
	q.Set("key", key)
	body, err := panGet(ctx, client, target.URL, q)
	if err != nil {
		return "", err
	}
	if !panSuccess(body) {
		return "", fmt.Errorf("op failed")
	}
	return body, nil
}

func panGet(ctx context.Context, client *http.Client, rawURL string, q url.Values) (string, error) {
	u, err := url.Parse(rawURL)
	if err != nil {
		return "", err
	}
	u.Path = "/api/"
	u.RawQuery = q.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.String(), nil)
	if err != nil {
		return "", err
	}
	resp, err := client.Do(req)
	if err != nil {
		// The request URL carries the password or API key in its query.
		var urlErr *url.Error
		if errors.As(err, &urlErr) {
			err = urlErr.Err
		}
		return "", fmt.Errorf("%w: %s", errUnreachable, err.Error())
	}
	defer resp.Body.Close()
	buf, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return "", err
	}
	if resp.StatusCode >= 300 {
		return "", fmt.Errorf("http %d", resp.StatusCode)
	}
	return string(buf), nil
}

func xmlText(body, tag string) string {
	decoder := xml.NewDecoder(strings.NewReader(body))
	var capture bool
	var b strings.Builder
	for {
		tok, err := decoder.Token()
		if err != nil {
			break
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == tag {
				capture = true
				b.Reset()
			}
		case xml.EndElement:
			if t.Name.Local == tag && capture {
				return strings.TrimSpace(b.String())
			}
		case xml.CharData:
			if capture {
				b.Write(t)
			}
		}
	}
	return ""
}

func panInterfaces(body string) []Iface {
	decoder := xml.NewDecoder(strings.NewReader(body))
	var current *Iface
	var field string
	var out []Iface
	index := map[string]int{}
	// "show interface all" lists a port under hw with its state and again
	// under ifnet with its running address and zone.
	flush := func() {
		if current != nil && current.Name != "" {
			if i, ok := index[current.Name]; ok {
				if out[i].Address == "" {
					out[i].Address = current.Address
				}
				if out[i].Oper == "" {
					out[i].Oper = current.Oper
				}
				if out[i].Zone == "" {
					out[i].Zone = current.Zone
				}
			} else {
				index[current.Name] = len(out)
				out = append(out, *current)
			}
		}
		current = nil
	}
	for {
		tok, err := decoder.Token()
		if err != nil {
			flush()
			return out
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == "hw" || t.Name.Local == "entry" {
				flush()
				current = &Iface{}
				field = ""
				continue
			}
			if current != nil {
				field = t.Name.Local
			}
		case xml.EndElement:
			if t.Name.Local == "hw" || t.Name.Local == "entry" {
				flush()
			}
			field = ""
		case xml.CharData:
			if current == nil || field == "" {
				continue
			}
			text := strings.TrimSpace(string(t))
			if text == "" {
				continue
			}
			switch field {
			case "name":
				current.Name = text
			case "ip", "ipaddr", "addr":
				current.Address = text
			case "state", "status":
				current.Oper = strings.ToLower(text)
			case "zone":
				current.Zone = text
			}
		}
	}
}

const panRoot = "/config/devices/entry[@name='localhost.localdomain']"

func panVsys(tenant string) string {
	if tenant == "" {
		return "vsys1"
	}
	return tenant
}

func applyPaloAlto(ctx context.Context, client *http.Client, target Target, nics []Desired) error {
	key, err := panKey(ctx, client, target)
	if err != nil {
		return err
	}
	if panCommitQueued(ctx, client, target, key) {
		return ErrCommitQueued
	}
	changed := false
	for _, nic := range nics {
		if nic.Name == "" || nic.Address == "" {
			continue
		}
		pushed := PushedName(nic.Name, nic.Vlan)
		parent := panRoot + "/network/interface/ethernet/entry[@name='" + ParentName(nic.Name, nic.Vlan) + "']"
		xpath := parent
		if nic.Vlan > 0 {
			xpath = parent + "/layer3/units/entry[@name='" + pushed + "']"
		}
		current, err := panConfig(ctx, client, target, key, "get", xpath, "")
		if err != nil {
			return err
		}
		hasIP := strings.Contains(current, nic.Address)
		hasProfile := strings.Contains(current, "eda-ping")
		hasTag := nic.Vlan < 1 || strings.Contains(current, ">"+strconv.Itoa(nic.Vlan)+"<")
		if !hasIP || !hasTag {
			// The address is a named entry on layer3/ip. A nested entry inside a
			// layer3 element is stored as an empty ip node, and BGP then rejects
			// that address as a local-address reference.
			ipPath := xpath + "/ip"
			if nic.Vlan < 1 {
				ipPath = parent + "/layer3/ip"
			}
			if nic.Vlan > 0 && !hasTag {
				if _, err = panConfig(ctx, client, target, key, "set", xpath, "<tag>"+strconv.Itoa(nic.Vlan)+"</tag>"); err != nil {
					return err
				}
			}
			if !hasIP {
				if _, err = panConfig(ctx, client, target, key, "set", ipPath, `<entry name="`+nic.Address+`"/>`); err != nil {
					return err
				}
			}
			changed = true
		}
		profilePath := parent + "/layer3"
		if nic.Vlan > 0 {
			profilePath = xpath
		}
		if nic.AllowPing && !hasProfile {
			_, err = panConfig(ctx, client, target, key, "set",
				panRoot+"/network/profiles/interface-management-profile/entry[@name='eda-ping']",
				"<ping>yes</ping>")
			if err != nil {
				return err
			}
			if _, err = panConfig(ctx, client, target, key, "set", profilePath, "<interface-management-profile>eda-ping</interface-management-profile>"); err != nil {
				return err
			}
			changed = true
		}
		if !nic.AllowPing && hasProfile {
			if err = panDelete(ctx, client, target, key, profilePath+"/interface-management-profile"); err != nil {
				return err
			}
			changed = true
		}
		if nic.Zone == "" {
			continue
		}
		vsys := panVsys(nic.Tenant)
		if nic.Tenant != "" && vsys != "vsys1" {
			ipath := panRoot + "/vsys/entry[@name='" + vsys + "']/import/network/interface"
			if _, err = panConfig(ctx, client, target, key, "set", ipath, "<member>"+pushed+"</member>"); err != nil {
				return err
			}
			changed = true
		}
		zpath := panRoot + "/vsys/entry[@name='" + vsys + "']/zone/entry[@name='" + nic.Zone + "']/network/layer3"
		zone, err := panConfig(ctx, client, target, key, "get", zpath, "")
		if err != nil {
			return err
		}
		if strings.Contains(zone, ">"+pushed+"<") {
			continue
		}
		if _, err = panConfig(ctx, client, target, key, "set", zpath, "<member>"+pushed+"</member>"); err != nil {
			return err
		}
		changed = true
	}
	wantPing := false
	for _, nic := range nics {
		if nic.AllowPing && nic.Name != "" && nic.Address != "" {
			wantPing = true
		}
	}
	if changed && !wantPing {
		if err = panDeleteLoose(ctx, client, target, key, panRoot+"/network/profiles/interface-management-profile/entry[@name='eda-ping']"); err != nil {
			return err
		}
	}
	return panCommitChanges(ctx, client, target, key, changed)
}

// ErrCommitQueued means a Palo Alto commit is already waiting, so the
// change is left for the next poll.
var ErrCommitQueued = errors.New("palo alto commit already queued")

// panCommitQueued is true while a commit job waits behind another. A commit
// takes minutes on a small VM, and one per poll grows the queue without end.
func panCommitQueued(ctx context.Context, client *http.Client, target Target, key string) bool {
	body, err := panOp(ctx, client, target, key, "<show><jobs><pending></pending></jobs></show>")
	return err == nil && strings.Contains(body, "<type>Commit</type>")
}

// panLeftover holds the firewalls whose last commit by this collector failed.
// Its change already reads back as present, so the next poll retries the
// commit. Other pending changes, for example an operator's edit in the web
// UI, are never committed on their own.
var panLeftover = struct {
	sync.Mutex
	urls map[string]bool
}{urls: map[string]bool{}}

func panCommitChanges(ctx context.Context, client *http.Client, target Target, key string, changed bool) error {
	panLeftover.Lock()
	retry := panLeftover.urls[target.URL]
	panLeftover.Unlock()
	if !changed && !retry {
		return nil
	}
	if !changed {
		body, err := panOp(ctx, client, target, key, "<check><pending-changes></pending-changes></check>")
		if err != nil || xmlText(body, "result") != "yes" {
			panLeftoverSet(target.URL, false)
			return nil
		}
	}
	body, err := panCommit(ctx, client, target, key)
	if err != nil {
		panLeftoverSet(target.URL, true)
		return err
	}
	if !panSuccess(body) {
		panLeftoverSet(target.URL, true)
		return fmt.Errorf("palo alto API commit failed: %s", panDetail(body))
	}
	panLeftoverSet(target.URL, false)
	if job := xmlText(body, "job"); job != "" && target.OnCommit != nil {
		target.OnCommit(job)
	}
	return nil
}

func panLeftoverSet(url string, failed bool) {
	panLeftover.Lock()
	defer panLeftover.Unlock()
	if failed {
		panLeftover.urls[url] = true
	} else {
		delete(panLeftover.urls, url)
	}
}

// CommitJob is one Palo Alto commit job. Status is PEND, ACT or FIN; Result
// is OK or FAIL once finished.
type CommitJob struct {
	ID     string
	Status string
	Result string
	Detail string
}

// PaloAltoJob reads one commit job. Read-only.
func PaloAltoJob(ctx context.Context, target Target, id string) (CommitJob, error) {
	out := CommitJob{ID: id}
	for _, r := range id {
		if r < '0' || r > '9' {
			return out, fmt.Errorf("job id %q", id)
		}
	}
	client, err := apiClient(target)
	if err != nil {
		return out, err
	}
	key, err := panKey(ctx, client, target)
	if err != nil {
		return out, err
	}
	body, err := panOp(ctx, client, target, key, "<show><jobs><id>"+id+"</id></jobs></show>")
	if err != nil {
		return out, err
	}
	return parsePanJob(id, body), nil
}

func parsePanJob(id, body string) CommitJob {
	out := CommitJob{ID: id, Status: xmlText(body, "status"), Result: xmlText(body, "result")}
	if out.Result == "FAIL" {
		out.Detail = panDetail(xmlText(body, "details"))
	}
	return out
}

func panConfig(ctx context.Context, client *http.Client, target Target, key, action, xpath, element string) (string, error) {
	q := url.Values{}
	q.Set("type", "config")
	q.Set("action", action)
	q.Set("xpath", xpath)
	q.Set("key", key)
	if element != "" {
		q.Set("element", element)
	}
	body, err := panGet(ctx, client, target.URL, q)
	if err != nil {
		return "", err
	}
	if action != "get" && !panSuccess(body) {
		return body, fmt.Errorf("palo alto API config %s failed: %s", action, panDetail(body))
	}
	return body, nil
}

func panBGP(body string) []Session {
	return panRecords(body, "ebgp")
}

// panEvents prefers the opaque description over the event ID and skips the
// collector's own logins, which change on every poll and would hide real events.
func panEvents(body, user string) []Event {
	dec := xml.NewDecoder(strings.NewReader(body))
	var out []Event
	var cur Event
	var field, opaque, eventID, subtype string
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == "entry" {
				cur = Event{}
				opaque, eventID, subtype = "", "", ""
			}
			field = t.Name.Local
		case xml.CharData:
			text := strings.TrimSpace(string(t))
			if text == "" {
				continue
			}
			switch field {
			case "receive_time", "time":
				if cur.Time == "" {
					cur.Time = text
				}
			case "severity":
				cur.Severity = text
			case "subtype":
				subtype = text
			case "opaque":
				opaque = text
			case "eventid", "msg":
				if eventID == "" {
					eventID = text
				}
			}
		case xml.EndElement:
			if t.Name.Local == "entry" {
				cur.Message = opaque
				if cur.Message == "" {
					cur.Message = eventID
				}
				if cur.Message != "" && !panSelfLogin(subtype, eventID, opaque, user) {
					out = append(out, cur)
					if len(out) == 5 {
						return out
					}
				}
			}
			field = ""
		}
	}
	return out
}

func panSelfLogin(subtype, eventID, opaque, user string) bool {
	if user == "" {
		return false
	}
	switch {
	case subtype == "auth" && eventID == "auth-success":
		return strings.Contains(opaque, "user '"+user+"'")
	case subtype == "general":
		return strings.HasPrefix(opaque, "User "+user+" logged in via ") ||
			strings.HasPrefix(opaque, "User "+user+" logged out via ")
	}
	return false
}

func panRecords(body, mode string) []Session {
	dec := xml.NewDecoder(strings.NewReader(body))
	var out []Session
	var cur Session
	var field string
	depth := 0
	peerDepth := 0
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if t.Name.Local == "entry" {
				depth++
				for _, attr := range t.Attr {
					if attr.Name.Local == "peer" {
						cur = Session{Mode: mode, Neighbor: attr.Value}
						peerDepth = depth
					}
				}
			}
			field = t.Name.Local
		case xml.CharData:
			if peerDepth == 0 {
				continue
			}
			text := strings.TrimSpace(string(t))
			if text == "" {
				continue
			}
			switch field {
			case "peer-address":
				host := strings.Split(text, ":")[0]
				if host != "" {
					cur.Neighbor = host
				}
			case "status", "state":
				if cur.State == "" {
					cur.State = text
				}
			}
		case xml.EndElement:
			if t.Name.Local == "entry" {
				if depth == peerDepth && peerDepth != 0 && (cur.Neighbor != "" || cur.State != "") {
					out = append(out, cur)
					cur = Session{}
					peerDepth = 0
				}
				if depth > 0 {
					depth--
				}
			}
			field = ""
		}
	}
	return out
}

func panBGPBase(tenant string) string {
	vsys := panVsys(tenant)
	if tenant == "" || vsys == "vsys1" {
		return panRoot + "/network/virtual-router/entry[@name='default']/protocol/bgp"
	}
	return panRoot + "/vsys/entry[@name='" + vsys + "']/network/virtual-router/entry[@name='default']/protocol/bgp"
}

func applyPaloAltoSessions(ctx context.Context, client *http.Client, target Target, sessions []SessionConfig) error {
	if len(sessions) == 0 {
		return nil
	}
	key, err := panKey(ctx, client, target)
	if err != nil {
		return err
	}
	if panCommitQueued(ctx, client, target, key) {
		return ErrCommitQueued
	}
	groups := map[string][]SessionConfig{}
	for _, session := range sessions {
		groups[panVsys(session.Tenant)] = append(groups[panVsys(session.Tenant)], session)
	}
	changed := false
	for _, list := range groups {
		did, err := applyPaloAltoVsys(ctx, client, target, key, list)
		if err != nil {
			return err
		}
		changed = changed || did
	}
	return panCommitChanges(ctx, client, target, key, changed)
}

func applyPaloAltoVsys(ctx context.Context, client *http.Client, target Target, key string, sessions []SessionConfig) (bool, error) {
	base := panBGPBase(sessions[0].Tenant)
	current, err := panConfig(ctx, client, target, key, "get", base, "")
	if err != nil {
		return false, err
	}
	changed := false
	localAS := strconv.Itoa(sessions[0].PeerAS)
	if !strings.Contains(current, "<local-as>"+localAS+"</local-as>") {
		routerID := sessions[0].Neighbor
		if routerID == "" {
			routerID = strings.Split(sessions[0].LocalPrefix, "/")[0]
		}
		element := "<enable>yes</enable><local-as>" + localAS + "</local-as><router-id>" + routerID + "</router-id><install-route>yes</install-route>"
		if _, err = panConfig(ctx, client, target, key, "set", base, element); err != nil {
			return false, err
		}
		changed = true
	}
	for _, session := range sessions {
		if strings.Contains(current, ">"+session.Gateway+"<") {
			continue
		}
		name := strings.ReplaceAll(session.Interface, "/", "-")
		if name == "" {
			name = strings.ReplaceAll(session.Gateway, ".", "-")
		}
		xpath := base + "/peer-group/entry[@name='eda']/peer/entry[@name='" + name + "']"
		element := "<enable>yes</enable><peer-as>" + strconv.Itoa(session.LocalAS) + "</peer-as>" +
			"<peer-address><ip>" + session.Gateway + "</ip></peer-address>" +
			"<local-address><interface>" + session.Interface + "</interface><ip>" + session.LocalPrefix + "</ip></local-address>"
		if _, err = panConfig(ctx, client, target, key, "set", base+"/peer-group/entry[@name='eda']", "<type><ebgp><remove-private-as>no</remove-private-as></ebgp></type>"); err != nil {
			return false, err
		}
		if _, err = panConfig(ctx, client, target, key, "set", xpath, element); err != nil {
			return false, err
		}
		changed = true
	}
	return changed, nil
}

func panSystemLog(ctx context.Context, client *http.Client, target Target, key string) (string, error) {
	q := url.Values{}
	q.Set("type", "log")
	q.Set("log-type", "system")
	q.Set("nlogs", eventRows)
	q.Set("key", key)
	body, err := panGet(ctx, client, target.URL, q)
	if err != nil || !panSuccess(body) {
		if err == nil {
			err = fmt.Errorf("log query failed")
		}
		return "", err
	}
	job := xmlText(body, "job")
	if job == "" || strings.Contains(body, "<entry") {
		return body, nil
	}
	for range 4 {
		time.Sleep(200 * time.Millisecond)
		poll := url.Values{}
		poll.Set("type", "log")
		poll.Set("action", "get")
		poll.Set("job-id", job)
		poll.Set("key", key)
		body, err = panGet(ctx, client, target.URL, poll)
		if err != nil {
			return "", err
		}
		if strings.Contains(body, "<entry") || strings.Contains(body, ">FIN<") {
			return body, nil
		}
	}
	return body, nil
}

func panSuccess(body string) bool {
	compact := strings.ReplaceAll(body, " ", "")
	compact = strings.ReplaceAll(compact, "'", "\"")
	return strings.Contains(compact, `status="success"`)
}

func panDetail(body string) string {
	text := strings.ReplaceAll(body, "\n", " ")
	start := strings.Index(text, "CDATA[")
	if start >= 0 {
		text = text[start+6:]
		if end := strings.Index(text, "]]>"); end >= 0 {
			text = text[:end]
		}
	}
	text = strings.Join(strings.Fields(text), " ")
	if len(text) > 240 {
		text = text[:240]
	}
	return text
}

func panDelete(ctx context.Context, client *http.Client, target Target, key, xpath string) error {
	return panDeleteMatch(ctx, client, target, key, xpath, false)
}

func panDeleteLoose(ctx context.Context, client *http.Client, target Target, key, xpath string) error {
	return panDeleteMatch(ctx, client, target, key, xpath, true)
}

func panDeleteMatch(ctx context.Context, client *http.Client, target Target, key, xpath string, inUseOK bool) error {
	body, err := panConfig(ctx, client, target, key, "delete", xpath, "")
	if err == nil {
		return nil
	}
	low := strings.ToLower(body + " " + err.Error())
	if strings.Contains(low, "not found") || strings.Contains(low, "no such") || strings.Contains(low, "does not exist") || strings.Contains(low, "object not present") || strings.Contains(low, "invalid object") {
		return nil
	}
	if inUseOK && (strings.Contains(low, "in use") || strings.Contains(low, "referenced") || strings.Contains(low, "still used")) {
		return nil
	}
	return err
}

func withdrawPaloAlto(ctx context.Context, client *http.Client, target Target, items []ManagedNIC) error {
	key, err := panKey(ctx, client, target)
	if err != nil {
		return err
	}
	if panCommitQueued(ctx, client, target, key) {
		return ErrCommitQueued
	}
	changed := false
	for _, item := range items {
		if item.StaleAddress != "" && item.Name != "" {
			xpath := panRoot + "/network/interface/ethernet/entry[@name='" + ParentName(item.Name, item.Vlan) + "']/layer3"
			if item.Vlan > 0 {
				xpath += "/units/entry[@name='" + item.Name + "']"
			}
			if err := panDelete(ctx, client, target, key, xpath+"/ip/entry[@name='"+item.StaleAddress+"']"); err != nil {
				return err
			}
			changed = true
		}
		if item.StaleGateway != "" {
			xpath := panBGPBase(item.Tenant) + "/peer-group/entry[@name='eda']/peer/entry[@name='" + strings.ReplaceAll(item.StaleGateway, ".", "-") + "']"
			if err := panDelete(ctx, client, target, key, xpath); err != nil {
				return err
			}
			changed = true
		}
		if item.Mode == "ebgp" && item.Gateway != "" {
			name := strings.ReplaceAll(item.Name, "/", "-")
			if name == "" {
				name = strings.ReplaceAll(item.Gateway, ".", "-")
			}
			xpath := panBGPBase(item.Tenant) + "/peer-group/entry[@name='eda']/peer/entry[@name='" + name + "']"
			if err := panDelete(ctx, client, target, key, xpath); err != nil {
				return err
			}
			changed = true
		}
		if !item.Configure || item.Name == "" {
			continue
		}
		vsys := panVsys(item.Tenant)
		if item.Zone != "" {
			xpath := panRoot + "/vsys/entry[@name='" + vsys + "']/zone/entry[@name='" + item.Zone + "']/network/layer3/member[text()='" + item.Name + "']"
			if err := panDelete(ctx, client, target, key, xpath); err != nil {
				return err
			}
			changed = true
		}
		parent := ParentName(item.Name, item.Vlan)
		if item.Vlan > 0 {
			xpath := panRoot + "/network/interface/ethernet/entry[@name='" + parent + "']/layer3/units/entry[@name='" + item.Name + "']"
			if err := panDelete(ctx, client, target, key, xpath); err != nil {
				return err
			}
			changed = true
		} else if item.Address != "" {
			base := panRoot + "/network/interface/ethernet/entry[@name='" + item.Name + "']/layer3"
			if err := panDelete(ctx, client, target, key, base+"/ip/entry[@name='"+item.Address+"']"); err != nil {
				return err
			}
			if err := panDelete(ctx, client, target, key, base+"/interface-management-profile"); err != nil {
				return err
			}
			changed = true
		}
		if item.Tenant != "" && vsys != "vsys1" {
			xpath := panRoot + "/vsys/entry[@name='" + vsys + "']/import/network/interface/member[text()='" + item.Name + "']"
			if err := panDelete(ctx, client, target, key, xpath); err != nil {
				return err
			}
			changed = true
		}
	}
	if err := panDeleteLoose(ctx, client, target, key, panRoot+"/network/profiles/interface-management-profile/entry[@name='eda-ping']"); err != nil {
		return err
	}
	return panCommitChanges(ctx, client, target, key, changed)
}

func panCommit(ctx context.Context, client *http.Client, target Target, key string) (string, error) {
	q := url.Values{}
	q.Set("type", "commit")
	q.Set("cmd", "<commit></commit>")
	q.Set("key", key)
	return panGet(ctx, client, target.URL, q)
}
