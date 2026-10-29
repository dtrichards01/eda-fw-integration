package probe

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
)

// VTEPLoopback is the FortiGate loopback that carries a VTEP address.
// FortiGate interface names are global, so it serves one VDOM.
const VTEPLoopback = "eda-vtep"

// ServiceConfig is one Advanced Networking service on a FortiGate: an EVPN
// instance and a VXLAN interface over the underlay NIC.
type ServiceConfig struct {
	CRName string
	Tenant string
	// Source is the interface the VXLAN uses as its local VTEP: the
	// underlay NIC, or VTEPLoopback when VTEP is set.
	Source string
	// VTEP is the loopback /32 written to VTEPLoopback. Empty uses the NIC.
	VTEP        string
	VNI         int
	EVI         int
	RouteTarget string
	Address     string
	AllowPing   bool
}

// Interface is the FortiGate VXLAN interface name for this service.
func (s ServiceConfig) Interface() string {
	return "vxlan" + strconv.Itoa(s.VNI)
}

// ApplyServices writes the VXLAN services. Only FortiGate takes them.
func ApplyServices(ctx context.Context, target Target, services []ServiceConfig) error {
	if len(services) == 0 {
		return nil
	}
	if target.Vendor != "fortinet" {
		return fmt.Errorf("vendor %s does not take Advanced Networking services", target.Vendor)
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
	return applyFortiGateServices(ctx, client, target, services)
}

func applyFortiGateServices(ctx context.Context, client *http.Client, target Target, services []ServiceConfig) error {
	token, err := fgLogin(ctx, client, target)
	if err != nil {
		return err
	}
	var failed []string
	loopbacks := map[string]string{}
	noLoopback := map[string]bool{}
	for _, svc := range services {
		if svc.VTEP == "" {
			continue
		}
		vdom := fgVdom(svc.Tenant)
		if prior, ok := loopbacks[vdom]; ok {
			if prior != svc.VTEP {
				failed = append(failed, VTEPLoopback+": vdom "+vdom+" has VTEP "+prior+" and "+svc.VTEP)
				noLoopback[vdom] = true
			}
			continue
		}
		loopbacks[vdom] = svc.VTEP
		if err := fgEnsureLoopback(ctx, client, target, token, svc.Tenant, svc.VTEP); err != nil {
			failed = append(failed, VTEPLoopback+": "+err.Error())
			noLoopback[vdom] = true
		}
	}
	for _, svc := range services {
		// Moving a VXLAN onto a loopback that is not there deletes it.
		if svc.VTEP != "" && noLoopback[fgVdom(svc.Tenant)] {
			continue
		}
		if err := applyFortiGateService(ctx, client, target, token, svc); err != nil {
			failed = append(failed, svc.Interface()+": "+err.Error())
		}
	}
	if len(failed) > 0 {
		return fmt.Errorf("fortigate services: %s", strings.Join(failed, "; "))
	}
	return nil
}

func applyFortiGateService(ctx context.Context, client *http.Client, target Target, token string, svc ServiceConfig) error {
	query := fgVdomQuery(svc.Tenant)
	targets := []map[string]any{{"route-target": svc.RouteTarget}}
	evpn := map[string]any{"id": svc.EVI, "import-rt": targets, "export-rt": targets}
	evpnItem := "/api/v2/cmdb/system/evpn/" + strconv.Itoa(svc.EVI) + "?" + query
	row, err := fgItem(ctx, client, target, token, evpnItem)
	if err != nil {
		return err
	}
	switch {
	case row == nil:
		err = fgSend(ctx, client, target, token, http.MethodPost, "/api/v2/cmdb/system/evpn?"+query, evpn)
	case !fgTargets(row["import-rt"], svc.RouteTarget) || !fgTargets(row["export-rt"], svc.RouteTarget):
		err = fgSend(ctx, client, target, token, http.MethodPut, evpnItem, evpn)
	}
	if err != nil {
		return err
	}
	name := svc.Interface()
	vxlan := map[string]any{
		"name":       name,
		"interface":  svc.Source,
		"vni":        svc.VNI,
		"evpn-id":    svc.EVI,
		"ip-version": "ipv4-unicast",
	}
	vxlanItem := "/api/v2/cmdb/system/vxlan/" + url.PathEscape(name) + "?" + query
	row, err = fgItem(ctx, client, target, token, vxlanItem)
	if err != nil {
		return err
	}
	switch {
	case row == nil:
		err = fgSend(ctx, client, target, token, http.MethodPost, "/api/v2/cmdb/system/vxlan?"+query, vxlan)
	case firstString(row, "interface") != svc.Source || fgNumber(row["vni"]) != svc.VNI || fgNumber(row["evpn-id"]) != svc.EVI:
		err = fgSend(ctx, client, target, token, http.MethodPut, vxlanItem, vxlan)
		if err != nil && firstString(row, "interface") != svc.Source {
			// FortiOS can refuse to move a VXLAN to another source interface.
			err = fgSend(ctx, client, target, token, http.MethodDelete, vxlanItem, nil)
			if err == nil {
				err = fgSend(ctx, client, target, token, http.MethodPost, "/api/v2/cmdb/system/vxlan?"+query, vxlan)
			}
		}
	}
	if err != nil {
		return err
	}
	wantIP, err := cidrToFortiGate(svc.Address)
	if err != nil {
		return err
	}
	ifItem := "/api/v2/cmdb/system/interface/" + url.PathEscape(name) + "?" + query
	row, err = fgItem(ctx, client, target, token, ifItem)
	if err != nil {
		return err
	}
	if row == nil {
		return fmt.Errorf("VXLAN interface %s was not created", name)
	}
	access := withPing(firstString(row, "allowaccess"), svc.AllowPing)
	if firstString(row, "ip") == wantIP && firstString(row, "allowaccess") == access {
		return nil
	}
	return fgSend(ctx, client, target, token, http.MethodPut, ifItem, map[string]any{
		"ip":          wantIP,
		"allowaccess": access,
	})
}

// fgItem returns one CMDB row, or nil when the API reports it missing.
func fgItem(ctx context.Context, client *http.Client, target Target, token, path string) (map[string]any, error) {
	body, err := fgGet(ctx, client, target, token, path)
	if err != nil {
		if fgGone(err) {
			return nil, nil
		}
		return nil, err
	}
	rows := fgRows(body)
	if len(rows) == 0 {
		return nil, nil
	}
	return rows[0], nil
}

func fgEnsureLoopback(ctx context.Context, client *http.Client, target Target, token, tenant, address string) error {
	wantIP, err := cidrToFortiGate(address)
	if err != nil {
		return err
	}
	query := fgVdomQuery(tenant)
	item := "/api/v2/cmdb/system/interface/" + url.PathEscape(VTEPLoopback) + "?" + query
	row, err := fgItem(ctx, client, target, token, item)
	if err != nil {
		return err
	}
	if row == nil {
		return fgSend(ctx, client, target, token, http.MethodPost, "/api/v2/cmdb/system/interface?"+query, map[string]any{
			"name":        VTEPLoopback,
			"vdom":        fgVdom(tenant),
			"type":        "loopback",
			"ip":          wantIP,
			"allowaccess": "ping",
			"status":      "up",
		})
	}
	if kind := firstString(row, "type"); kind != "loopback" {
		return fmt.Errorf("%s exists as type %s, not loopback", VTEPLoopback, kind)
	}
	if firstString(row, "ip") == wantIP {
		return nil
	}
	return fgSend(ctx, client, target, token, http.MethodPut, item, map[string]any{"ip": wantIP})
}

func fgRemoveLoopback(ctx context.Context, client *http.Client, target Target, token, tenant string) error {
	path := "/api/v2/cmdb/system/interface/" + url.PathEscape(VTEPLoopback) + "?" + fgVdomQuery(tenant)
	if err := fgSend(ctx, client, target, token, http.MethodDelete, path, nil); err != nil && !fgGone(err) {
		return err
	}
	return nil
}

func fgTargets(value any, want string) bool {
	rows := fgNeighborList(value)
	return len(rows) == 1 && firstString(rows[0], "route-target") == want
}

func withdrawFortiGateServices(ctx context.Context, client *http.Client, target Target, token string, item ManagedNIC) []string {
	var failed []string
	for _, svc := range item.Services {
		query := fgVdomQuery(svc.Tenant)
		if svc.Interface != "" {
			path := "/api/v2/cmdb/system/vxlan/" + url.PathEscape(svc.Interface) + "?" + query
			if err := fgSend(ctx, client, target, token, http.MethodDelete, path, nil); err != nil && !fgGone(err) {
				failed = append(failed, item.CRName+" "+svc.Interface+": "+err.Error())
				continue
			}
		}
		if svc.EVI > 0 {
			path := "/api/v2/cmdb/system/evpn/" + strconv.Itoa(svc.EVI) + "?" + query
			if err := fgSend(ctx, client, target, token, http.MethodDelete, path, nil); err != nil && !fgGone(err) {
				failed = append(failed, item.CRName+" evpn "+strconv.Itoa(svc.EVI)+": "+err.Error())
			}
		}
	}
	return failed
}

// fgPrefix turns 10.23.0.0/24 into the FortiGate "10.23.0.0 255.255.255.0" form.
func fgPrefix(prefix string) (string, error) {
	_, network, err := net.ParseCIDR(prefix)
	if err != nil {
		return "", fmt.Errorf("prefix %s: %w", prefix, err)
	}
	if network.IP.To4() == nil {
		return "", fmt.Errorf("prefix %s is not ipv4", prefix)
	}
	return network.IP.String() + " " + net.IP(network.Mask).String(), nil
}

// NetworkOf is the subnet of an interface address, for example 10.23.0.0/24.
func NetworkOf(address string) string {
	_, network, err := net.ParseCIDR(address)
	if err != nil {
		return ""
	}
	return network.String()
}

func fgNetworkID(bgp map[string]any, prefix string) int {
	for _, row := range fgNeighborList(bgp["network"]) {
		if firstString(row, "prefix") == prefix {
			return fgNumber(row["id"])
		}
	}
	return 0
}

func fgEnsureNetwork(ctx context.Context, client *http.Client, target Target, token, query string, bgp map[string]any, prefix string) error {
	want, err := fgPrefix(prefix)
	if err != nil {
		return err
	}
	if fgNetworkID(bgp, want) > 0 {
		return nil
	}
	return fgSend(ctx, client, target, token, http.MethodPost, "/api/v2/cmdb/router/bgp/network?"+query, map[string]any{"prefix": want})
}

func fgRemoveNetwork(ctx context.Context, client *http.Client, target Target, token, tenant, prefix string) error {
	want, err := fgPrefix(prefix)
	if err != nil {
		return err
	}
	query := fgVdomQuery(tenant)
	body, err := fgGet(ctx, client, target, token, "/api/v2/cmdb/router/bgp?"+query)
	if err != nil {
		return err
	}
	id := fgNetworkID(fgBGPObject(body), want)
	if id < 1 {
		return nil
	}
	path := "/api/v2/cmdb/router/bgp/network/" + strconv.Itoa(id) + "?" + query
	if err := fgSend(ctx, client, target, token, http.MethodDelete, path, nil); err != nil && !fgGone(err) {
		return err
	}
	return nil
}

func fgTenants(body map[string]any) []string {
	var out []string
	for _, row := range fgRows(body) {
		if name := firstString(row, "name"); name != "" {
			out = append(out, name)
		}
	}
	return out
}
