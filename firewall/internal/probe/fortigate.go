package probe

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
)

func pollFortiGate(ctx context.Context, client *http.Client, target Target, result Result) (Result, error) {
	token, err := fgLogin(ctx, client, target)
	if err != nil {
		return markAPIError(result, err, true), nil
	}
	statusBody, err := fgGet(ctx, client, target, token, "/api/v2/monitor/system/status")
	if err != nil {
		return markAPIError(result, err, false), nil
	}
	info := fgResults(statusBody)
	result.Reachable = true
	result.APIOk = true
	result.Version = firstString(info, "version")
	result.Serial = firstString(info, "serial")
	result.Model = firstString(info, "model", "model_name", "platform")
	result.License = fgLicense(info)
	result.Message = "API ok"
	ifBody, err := fgGet(ctx, client, target, token, "/api/v2/cmdb/system/interface")
	if err == nil {
		result.Ifaces = fgInterfaces(ifBody)
		result.Ports = fgPorts(ifBody)
	}
	if bgpBody, err := fgGet(ctx, client, target, token, "/api/v2/monitor/router/bgp/neighbors"); err == nil {
		localAS := 0
		if cfg, err := fgGet(ctx, client, target, token, "/api/v2/cmdb/router/bgp"); err == nil {
			localAS = fgNumber(fgBGPObject(cfg)["as"])
		}
		result.BGP = fgBGP(bgpBody, localAS)
	}
	if evBody, err := fgGet(ctx, client, target, token, "/api/v2/log/memory/event/system?rows="+eventRows); err == nil {
		result.Events = fgEvents(evBody, target.Username)
	}
	if vdomBody, err := fgGet(ctx, client, target, token, "/api/v2/cmdb/system/vdom"); err == nil {
		result.Tenants = fgTenants(vdomBody)
	}
	return result, nil
}

func fgLogin(ctx context.Context, client *http.Client, target Target) (string, error) {
	form := url.Values{}
	form.Set("username", target.Username)
	form.Set("secretkey", target.Password)
	form.Set("ajax", "1")
	u, err := url.Parse(target.URL)
	if err != nil {
		return "", err
	}
	u.Path = "/logincheck"
	u.RawQuery = ""
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, u.String(), strings.NewReader(form.Encode()))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("%w: %s", errUnreachable, err.Error())
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<20))
	for _, cookie := range resp.Cookies() {
		if strings.HasPrefix(cookie.Name, "ccsrftoken") {
			return strings.Trim(cookie.Value, `"`), nil
		}
	}
	return "", fmt.Errorf("csrf cookie missing")
}

func fgGet(ctx context.Context, client *http.Client, target Target, token, path string) (map[string]any, error) {
	u, err := url.Parse(target.URL)
	if err != nil {
		return nil, err
	}
	u.Path, u.RawQuery = splitQuery(path)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.String(), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("X-CSRFTOKEN", token)
	resp, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %s", errUnreachable, err.Error())
	}
	defer resp.Body.Close()
	buf, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode >= 300 {
		return nil, fmt.Errorf("http %d", resp.StatusCode)
	}
	var body map[string]any
	if err := json.Unmarshal(buf, &body); err != nil {
		return nil, err
	}
	return body, nil
}

func fgResults(body map[string]any) map[string]any {
	switch results := body["results"].(type) {
	case map[string]any:
		return results
	default:
		return body
	}
}

func firstString(m map[string]any, keys ...string) string {
	for _, key := range keys {
		if v, ok := m[key].(string); ok && v != "" {
			return v
		}
	}
	return ""
}

func fgLicense(info map[string]any) string {
	for _, key := range []string{"license_status", "vm_license", "license"} {
		switch v := info[key].(type) {
		case string:
			if v != "" {
				return v
			}
		case map[string]any:
			if s := firstString(v, "status", "state", "valid"); s != "" {
				return s
			}
			return "present"
		}
	}
	return "unknown"
}

func fgInterfaces(body map[string]any) []Iface {
	raw, ok := body["results"].([]any)
	if !ok {
		return nil
	}
	out := make([]Iface, 0, len(raw))
	for _, item := range raw {
		row, ok := item.(map[string]any)
		if !ok {
			continue
		}
		name := firstString(row, "name")
		if name == "" {
			continue
		}
		out = append(out, Iface{
			Name:    name,
			Address: fgAddress(firstString(row, "ip")),
			Oper:    strings.ToLower(firstString(row, "status")),
			// role (lan, wan, dmz) is not a zone, and the push never writes one,
			// so FortiGate reports no zone rather than a false mismatch.
			Zone: firstString(row, "zone"),
		})
	}
	return out
}

// fgPorts lists CMDB interfaces of type physical.
func fgPorts(body map[string]any) []string {
	raw, _ := body["results"].([]any)
	var out []string
	for _, item := range raw {
		row, ok := item.(map[string]any)
		if !ok || firstString(row, "type") != "physical" {
			continue
		}
		if name := firstString(row, "name"); name != "" {
			out = append(out, name)
		}
	}
	return out
}

func fgAddress(ip string) string {
	fields := strings.Fields(ip)
	if len(fields) != 2 || fields[0] == "0.0.0.0" {
		return ""
	}
	mask := net.ParseIP(fields[1])
	if mask == nil || mask.To4() == nil {
		return fields[0]
	}
	ones, _ := net.IPMask(mask.To4()).Size()
	return fmt.Sprintf("%s/%d", fields[0], ones)
}

func splitQuery(path string) (string, string) {
	base, query, ok := strings.Cut(path, "?")
	if !ok {
		return path, ""
	}
	return base, query
}

func fortiVdom(nics []Desired) string {
	vdom := ""
	for _, nic := range nics {
		if nic.Tenant == "" {
			continue
		}
		if vdom == "" {
			vdom = nic.Tenant
			continue
		}
		if vdom != nic.Tenant {
			return ""
		}
	}
	return vdom
}

func fortiCollection(nic Desired) string {
	path := "/api/v2/cmdb/system/interface"
	if nic.Tenant == "" {
		return path
	}
	return path + "?vdom=" + url.QueryEscape(nic.Tenant)
}

func fortiInterfacePath(nics []Desired) string {
	if vdom := fortiVdom(nics); vdom != "" {
		return "/api/v2/cmdb/system/interface?vdom=" + url.QueryEscape(vdom)
	}
	return "/api/v2/cmdb/system/interface"
}

func fortiInterfaceItem(nic Desired) string {
	path := "/api/v2/cmdb/system/interface/" + url.PathEscape(nic.Name)
	if nic.Tenant == "" {
		return path
	}
	return path + "?vdom=" + url.QueryEscape(nic.Tenant)
}

func applyFortiGate(ctx context.Context, client *http.Client, target Target, nics []Desired) error {
	token, err := fgLogin(ctx, client, target)
	if err != nil {
		return err
	}
	body, err := fgGet(ctx, client, target, token, fortiInterfacePath(nics))
	if err != nil {
		return err
	}
	current := map[string]map[string]any{}
	if raw, ok := body["results"].([]any); ok {
		for _, item := range raw {
			row, ok := item.(map[string]any)
			if !ok {
				continue
			}
			name := firstString(row, "name")
			if name != "" {
				current[name] = row
			}
		}
	}
	for _, nic := range nics {
		if nic.Name == "" || nic.Address == "" {
			continue
		}
		wantIP, err := cidrToFortiGate(nic.Address)
		if err != nil {
			return err
		}
		objectName := PushedName(nic.Name, nic.Vlan)
		row := current[objectName]
		access := ""
		if row != nil {
			access = firstString(row, "allowaccess")
		}
		access = withPing(access, nic.AllowPing)
		admin := "up"
		if !nic.Enabled {
			admin = "down"
		}
		vlanOK := nic.Vlan < 1 || (row != nil && fgNumber(row["vlanid"]) == nic.Vlan)
		if row != nil && firstString(row, "ip") == wantIP && strings.EqualFold(firstString(row, "status"), admin) && firstString(row, "allowaccess") == access && vlanOK {
			continue
		}
		payload := map[string]any{
			"name":        objectName,
			"ip":          wantIP,
			"allowaccess": access,
			"status":      admin,
		}
		if nic.Vlan > 0 {
			payload["type"] = "vlan"
			payload["vlanid"] = nic.Vlan
			payload["interface"] = nic.Name
		}
		if row == nil {
			payload["role"] = "lan"
			if nic.Vlan < 1 {
				payload["type"] = "physical"
			}
			if err := fgSend(ctx, client, target, token, http.MethodPost, fortiCollection(nic), payload); err != nil {
				return err
			}
			continue
		}
		path := "/api/v2/cmdb/system/interface/" + url.PathEscape(objectName)
		if nic.Tenant != "" {
			path += "?vdom=" + url.QueryEscape(nic.Tenant)
		}
		if err := fgSend(ctx, client, target, token, http.MethodPut, path, payload); err != nil {
			return err
		}
	}
	return nil
}

func fgSend(ctx context.Context, client *http.Client, target Target, token, method, path string, payload any) error {
	var body io.Reader
	if payload != nil {
		buf, err := json.Marshal(payload)
		if err != nil {
			return err
		}
		body = strings.NewReader(string(buf))
	}
	u, err := url.Parse(target.URL)
	if err != nil {
		return err
	}
	u.Path, u.RawQuery = splitQuery(path)
	req, err := http.NewRequestWithContext(ctx, method, u.String(), body)
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-CSRFTOKEN", token)
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("%w: %s", errUnreachable, err.Error())
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return err
	}
	if resp.StatusCode >= 300 {
		return fmt.Errorf("fortigate API %s %s: http %d", method, path, resp.StatusCode)
	}
	if len(raw) == 0 {
		return nil
	}
	var parsed map[string]any
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return nil
	}
	if status, ok := parsed["status"].(string); ok && status != "" && status != "success" {
		if method == http.MethodDelete && fgMissing(parsed) {
			return fmt.Errorf("fortigate API %s %s: http 404", method, path)
		}
		return fmt.Errorf("fortigate API %s %s: %s", method, path, status)
	}
	return nil
}

func fgMissing(body map[string]any) bool {
	switch code := body["http_status"].(type) {
	case float64:
		if int(code) == 404 {
			return true
		}
	case int:
		if code == 404 {
			return true
		}
	}
	switch code := body["error"].(type) {
	case float64:
		return int(code) == -3
	case int:
		return code == -3
	}
	return false
}

func fgVdom(tenant string) string {
	if tenant == "" {
		return "root"
	}
	return tenant
}

func fgVdomQuery(tenant string) string {
	return "vdom=" + url.QueryEscape(fgVdom(tenant))
}

func applyFortiGateSessions(ctx context.Context, client *http.Client, target Target, sessions []SessionConfig) error {
	if len(sessions) == 0 {
		return nil
	}
	token, err := fgLogin(ctx, client, target)
	if err != nil {
		return err
	}
	groups := map[string][]SessionConfig{}
	order := make([]string, 0)
	for _, session := range sessions {
		vdom := fgVdom(session.Tenant)
		if _, ok := groups[vdom]; !ok {
			order = append(order, vdom)
		}
		groups[vdom] = append(groups[vdom], session)
	}
	for _, vdom := range order {
		if err := applyFortiGateVDOM(ctx, client, target, token, vdom, groups[vdom]); err != nil {
			return err
		}
	}
	return nil
}

func applyFortiGateVDOM(ctx context.Context, client *http.Client, target Target, token, vdom string, sessions []SessionConfig) error {
	query := "vdom=" + url.QueryEscape(vdom)
	body, err := fgGet(ctx, client, target, token, "/api/v2/cmdb/router/bgp?"+query)
	if err != nil {
		return err
	}
	current := fgBGPObject(body)
	wantAS := sessions[0].PeerAS
	routerID := sessions[0].Neighbor
	for _, session := range sessions[1:] {
		if session.PeerAS != wantAS {
			return fmt.Errorf("vdom %s has more than one firewall AS", vdom)
		}
	}
	if fgNumber(current["as"]) != wantAS || firstString(current, "router-id") != routerID {
		if err := fgSend(ctx, client, target, token, http.MethodPut, "/api/v2/cmdb/router/bgp?"+query, map[string]any{
			"as":        wantAS,
			"router-id": routerID,
		}); err != nil {
			return err
		}
	}
	existing := map[string]map[string]any{}
	for _, row := range fgNeighborList(current["neighbor"]) {
		ip := firstString(row, "ip")
		if ip != "" {
			existing[ip] = row
		}
	}
	for _, session := range sessions {
		payload := map[string]any{
			"ip":            session.Gateway,
			"remote-as":     session.LocalAS,
			"interface":     session.Interface,
			"activate":      fgEnable(session.IPv4),
			"activate-evpn": fgEnable(session.EVPN),
		}
		if row, ok := existing[session.Gateway]; ok && fgNeighborCurrent(row, session) {
			continue
		}
		if _, ok := existing[session.Gateway]; ok {
			path := "/api/v2/cmdb/router/bgp/neighbor/" + url.PathEscape(session.Gateway) + "?" + query
			if err := fgSend(ctx, client, target, token, http.MethodPut, path, payload); err != nil {
				return err
			}
			continue
		}
		if err := fgSend(ctx, client, target, token, http.MethodPost, "/api/v2/cmdb/router/bgp/neighbor?"+query, payload); err != nil {
			return err
		}
	}
	for _, session := range sessions {
		if session.Advertise == "" {
			continue
		}
		if err := fgEnsureNetwork(ctx, client, target, token, query, current, session.Advertise); err != nil {
			return err
		}
	}
	return nil
}

func fgEnable(on bool) string {
	if on {
		return "enable"
	}
	return "disable"
}

func fgBGPObject(body map[string]any) map[string]any {
	switch results := body["results"].(type) {
	case map[string]any:
		return results
	case []any:
		if len(results) > 0 {
			if row, ok := results[0].(map[string]any); ok {
				return row
			}
		}
	}
	return map[string]any{}
}

func fgNeighborCurrent(row map[string]any, session SessionConfig) bool {
	if fgNumber(row["remote-as"]) != session.LocalAS || firstString(row, "interface") != session.Interface {
		return false
	}
	return firstString(row, "activate") == fgEnable(session.IPv4) &&
		firstString(row, "activate-evpn") == fgEnable(session.EVPN)
}

func withdrawFortiGate(ctx context.Context, client *http.Client, target Target, items []ManagedNIC) error {
	token, err := fgLogin(ctx, client, target)
	if err != nil {
		return err
	}
	var failed []string
	for _, item := range items {
		failed = append(failed, withdrawFortiGateServices(ctx, client, target, token, item)...)
		if item.Advertise != "" {
			if err := fgRemoveNetwork(ctx, client, target, token, item.Tenant, item.Advertise); err != nil {
				failed = append(failed, item.CRName+" network: "+err.Error())
			}
		}
		if item.VTEP != "" {
			if err := fgRemoveLoopback(ctx, client, target, token, item.Tenant); err != nil {
				failed = append(failed, item.CRName+" "+VTEPLoopback+": "+err.Error())
			}
		}
		for _, gateway := range []string{item.Gateway, item.StaleGateway} {
			if gateway == "" || (gateway == item.Gateway && item.Mode != "ebgp") {
				continue
			}
			path := "/api/v2/cmdb/router/bgp/neighbor/" + url.PathEscape(gateway) + "?" + fgVdomQuery(item.Tenant)
			if err := fgSend(ctx, client, target, token, http.MethodDelete, path, nil); err != nil && !fgGone(err) {
				failed = append(failed, item.CRName+" bgp: "+err.Error())
			}
		}
		if item.Configure && item.Name != "" && item.Name != "port1" && ParentName(item.Name, item.Vlan) != "port1" {
			path := "/api/v2/cmdb/system/interface/" + url.PathEscape(item.Name) + "?" + fgVdomQuery(item.Tenant)
			if item.Vlan > 0 {
				if err := fgSend(ctx, client, target, token, http.MethodDelete, path, nil); err != nil && !fgGone(err) {
					failed = append(failed, item.CRName+" interface: "+err.Error())
				}
			} else {
				payload := map[string]string{"ip": "0.0.0.0 0.0.0.0"}
				if err := fgSend(ctx, client, target, token, http.MethodPut, path, payload); err != nil && !fgGone(err) {
					failed = append(failed, item.CRName+" interface: "+err.Error())
				}
			}
		}
	}
	if len(failed) > 0 {
		return fmt.Errorf("fortigate withdraw: %s", strings.Join(failed, "; "))
	}
	return nil
}

func fgGone(err error) bool {
	if err == nil {
		return false
	}
	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "http 404") || strings.Contains(msg, "not found") || strings.Contains(msg, "does not exist") || strings.Contains(msg, "entry not found")
}

func fgClean(in map[string]any) map[string]any {
	out := map[string]any{}
	for key, value := range in {
		if strings.HasPrefix(key, "q_") {
			continue
		}
		out[key] = value
	}
	return out
}

func fgNumber(value any) int {
	switch n := value.(type) {
	case int:
		return n
	case int64:
		return int(n)
	case float64:
		return int(n)
	case string:
		parsed, err := strconv.Atoi(n)
		if err != nil {
			return 0
		}
		return parsed
	default:
		return 0
	}
}

func fgNeighborList(value any) []map[string]any {
	raw, ok := value.([]any)
	if !ok {
		return nil
	}
	out := make([]map[string]any, 0, len(raw))
	for _, item := range raw {
		row, ok := item.(map[string]any)
		if ok {
			out = append(out, fgClean(row))
		}
	}
	return out
}

// fgBGP reads the neighbor monitor. Mode is empty when either AS is unknown.
func fgBGP(body map[string]any, localAS int) []Session {
	var out []Session
	for _, row := range fgRows(body) {
		neighbor := firstString(row, "neighbor_ip", "ip", "neighbor", "remote_ip")
		state := firstString(row, "state", "status")
		if neighbor == "" && state == "" {
			continue
		}
		out = append(out, Session{Neighbor: neighbor, State: state, Mode: fgSessionMode(localAS, fgNumber(row["remote_as"]))})
	}
	return out
}

func fgSessionMode(localAS, remoteAS int) string {
	switch {
	case localAS == 0 || remoteAS == 0:
		return ""
	case localAS == remoteAS:
		return "ibgp"
	default:
		return "ebgp"
	}
}

// fgEvents skips the collector's own admin sessions and the periodic
// performance statistics. Both change on every poll and would hide real events.
func fgEvents(body map[string]any, user string) []Event {
	var out []Event
	for _, row := range fgRows(body) {
		action := firstString(row, "action")
		if action == "perf-stats" {
			continue
		}
		if (action == "login" || action == "logout") && user != "" && firstString(row, "user") == user {
			continue
		}
		msg := firstString(row, "msg", "logdesc", "action", "event")
		if msg == "" {
			continue
		}
		when := firstString(row, "time", "date", "eventtime")
		out = append(out, Event{
			Time:     when,
			Severity: firstString(row, "level", "severity"),
			Message:  msg,
		})
		if len(out) == 5 {
			break
		}
	}
	return out
}

func fgRows(body map[string]any) []map[string]any {
	switch results := body["results"].(type) {
	case []any:
		out := make([]map[string]any, 0, len(results))
		for _, item := range results {
			row, ok := item.(map[string]any)
			if ok {
				out = append(out, row)
			}
		}
		return out
	case map[string]any:
		return []map[string]any{results}
	default:
		return nil
	}
}

func cidrToFortiGate(cidr string) (string, error) {
	ip, network, err := net.ParseCIDR(cidr)
	if err != nil {
		return "", fmt.Errorf("address %s: %w", cidr, err)
	}
	ones, bits := network.Mask.Size()
	if bits != 32 || ip.To4() == nil {
		return "", fmt.Errorf("address %s is not ipv4", cidr)
	}
	mask := net.IP(net.CIDRMask(ones, 32)).String()
	return ip.String() + " " + mask, nil
}

func withPing(access string, allow bool) string {
	parts := strings.Fields(access)
	out := make([]string, 0, len(parts)+1)
	seen := false
	for _, part := range parts {
		if part == "ping" {
			seen = true
			if allow {
				out = append(out, part)
			}
			continue
		}
		out = append(out, part)
	}
	if allow && !seen {
		out = append(out, "ping")
	}
	return strings.Join(out, " ")
}
