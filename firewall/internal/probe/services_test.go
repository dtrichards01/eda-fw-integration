package probe

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

type fgCall struct {
	method string
	path   string
	query  string
	body   string
}

func fgRecorder(t *testing.T, get func(path string) (string, bool)) (*httptest.Server, func() []fgCall) {
	t.Helper()
	var mu sync.Mutex
	var calls []fgCall
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/logincheck" {
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
			return
		}
		buf, _ := io.ReadAll(r.Body)
		mu.Lock()
		calls = append(calls, fgCall{r.Method, r.URL.Path, r.URL.RawQuery, string(buf)})
		mu.Unlock()
		if r.Method == http.MethodGet {
			body, ok := get(r.URL.Path)
			if !ok {
				http.NotFound(w, r)
				return
			}
			_, _ = io.WriteString(w, body)
			return
		}
		_, _ = io.WriteString(w, `{"status":"success"}`)
	}))
	return srv, func() []fgCall {
		mu.Lock()
		defer mu.Unlock()
		return append([]fgCall(nil), calls...)
	}
}

func findCall(calls []fgCall, method, path string) (fgCall, bool) {
	for _, call := range calls {
		if call.method == method && call.path == path {
			return call, true
		}
	}
	return fgCall{}, false
}

func TestFailedLoopbackLeavesVXLANAlone(t *testing.T) {
	var mu sync.Mutex
	var calls []fgCall
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/logincheck" {
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
			return
		}
		mu.Lock()
		calls = append(calls, fgCall{method: r.Method, path: r.URL.Path})
		mu.Unlock()
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/api/v2/cmdb/system/interface":
			w.WriteHeader(http.StatusInternalServerError)
			_, _ = io.WriteString(w, `{"status":"error","error":-4}`)
		case r.Method == http.MethodGet:
			http.NotFound(w, r)
		default:
			_, _ = io.WriteString(w, `{"status":"success"}`)
		}
	}))
	defer srv.Close()
	err := ApplyServices(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []ServiceConfig{{
		CRName: "fortigate-2-local", Source: VTEPLoopback, VTEP: "10.252.0.2/32", VNI: 200, EVI: 100,
		RouteTarget: "1:100", Address: "10.200.0.1/24",
	}})
	if err == nil || !strings.Contains(err.Error(), VTEPLoopback) {
		t.Fatalf("want loopback error, got %v", err)
	}
	mu.Lock()
	defer mu.Unlock()
	for _, call := range calls {
		if strings.Contains(call.path, "/system/vxlan") || strings.Contains(call.path, "/system/evpn") || call.method == http.MethodDelete {
			t.Fatalf("touched services without the loopback: %s %s", call.method, call.path)
		}
	}
}

func TestFortiGateServiceCreatesEVPNAndVXLAN(t *testing.T) {
	srv, calls := fgRecorder(t, func(path string) (string, bool) {
		if path == "/api/v2/cmdb/system/interface/vxlan208" {
			return `{"results":[{"name":"vxlan208","ip":"0.0.0.0 0.0.0.0","allowaccess":""}]}`, true
		}
		return "", false
	})
	defer srv.Close()
	err := ApplyServices(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []ServiceConfig{{
		CRName: "fortigate-2-local", Source: "port2", VNI: 208, EVI: 108,
		RouteTarget: "1:108", Address: "10.208.0.1/24", AllowPing: true,
	}})
	if err != nil {
		t.Fatal(err)
	}
	got := calls()
	evpn, ok := findCall(got, http.MethodPost, "/api/v2/cmdb/system/evpn")
	if !ok || evpn.query != "vdom=root" || !strings.Contains(evpn.body, `"id":108`) ||
		!strings.Contains(evpn.body, `"import-rt":[{"route-target":"1:108"}]`) ||
		!strings.Contains(evpn.body, `"export-rt":[{"route-target":"1:108"}]`) {
		t.Fatalf("evpn %#v", evpn)
	}
	vxlan, ok := findCall(got, http.MethodPost, "/api/v2/cmdb/system/vxlan")
	if !ok || !strings.Contains(vxlan.body, `"name":"vxlan208"`) || !strings.Contains(vxlan.body, `"interface":"port2"`) ||
		!strings.Contains(vxlan.body, `"vni":208`) || !strings.Contains(vxlan.body, `"evpn-id":108`) {
		t.Fatalf("vxlan %#v", vxlan)
	}
	addr, ok := findCall(got, http.MethodPut, "/api/v2/cmdb/system/interface/vxlan208")
	if !ok || !strings.Contains(addr.body, `"ip":"10.208.0.1 255.255.255.0"`) || !strings.Contains(addr.body, `"allowaccess":"ping"`) {
		t.Fatalf("address %#v", addr)
	}
}

func TestFortiGateServiceSkipsMatching(t *testing.T) {
	srv, calls := fgRecorder(t, func(path string) (string, bool) {
		switch path {
		case "/api/v2/cmdb/system/evpn/108":
			return `{"results":[{"id":108,"import-rt":[{"route-target":"1:108"}],"export-rt":[{"route-target":"1:108"}]}]}`, true
		case "/api/v2/cmdb/system/vxlan/vxlan208":
			return `{"results":[{"name":"vxlan208","interface":"port2","vni":208,"evpn-id":108}]}`, true
		case "/api/v2/cmdb/system/interface/vxlan208":
			return `{"results":[{"name":"vxlan208","ip":"10.208.0.1 255.255.255.0","allowaccess":""}]}`, true
		}
		return "", false
	})
	defer srv.Close()
	err := ApplyServices(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []ServiceConfig{{Source: "port2", VNI: 208, EVI: 108, RouteTarget: "1:108", Address: "10.208.0.1/24"}})
	if err != nil {
		t.Fatal(err)
	}
	for _, call := range calls() {
		if call.method != http.MethodGet {
			t.Fatalf("unexpected write %#v", call)
		}
	}
}

func TestServicesRejectPaloAlto(t *testing.T) {
	err := ApplyServices(context.Background(), Target{Vendor: "paloalto", URL: "https://192.0.2.1"}, []ServiceConfig{{VNI: 208}})
	if err == nil {
		t.Fatal("palo alto took a VXLAN service")
	}
}

func TestFortiGateAdvancedSessionAdvertisesVTEP(t *testing.T) {
	srv, calls := fgRecorder(t, func(path string) (string, bool) {
		if path == "/api/v2/cmdb/router/bgp" {
			return `{"results":{"as":65202,"router-id":"10.23.0.1","neighbor":[],"network":[]}}`, true
		}
		return "", false
	})
	defer srv.Close()
	err := ApplySessions(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []SessionConfig{{
		Mode: "ebgp", LocalAS: 102, PeerAS: 65202, Neighbor: "10.23.0.1", Gateway: "10.23.0.254",
		Interface: "port2", IPv4: true, EVPN: true, Advertise: "10.23.0.0/24",
	}})
	if err != nil {
		t.Fatal(err)
	}
	got := calls()
	neighbor, ok := findCall(got, http.MethodPost, "/api/v2/cmdb/router/bgp/neighbor")
	if !ok || !strings.Contains(neighbor.body, `"activate":"enable"`) || !strings.Contains(neighbor.body, `"activate-evpn":"enable"`) {
		t.Fatalf("neighbor %#v", neighbor)
	}
	network, ok := findCall(got, http.MethodPost, "/api/v2/cmdb/router/bgp/network")
	if !ok || !strings.Contains(network.body, `"prefix":"10.23.0.0 255.255.255.0"`) {
		t.Fatalf("network %#v", network)
	}
}

func TestFortiGateClassicSessionLeavesEVPNOff(t *testing.T) {
	srv, calls := fgRecorder(t, func(path string) (string, bool) {
		if path == "/api/v2/cmdb/router/bgp" {
			return `{"results":{"as":65201,"router-id":"10.21.0.1"}}`, true
		}
		return "", false
	})
	defer srv.Close()
	err := ApplySessions(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []SessionConfig{{
		Mode: "ebgp", LocalAS: 65001, PeerAS: 65201, Neighbor: "10.21.0.1", Gateway: "10.21.0.254",
		Interface: "port2", IPv4: true,
	}})
	if err != nil {
		t.Fatal(err)
	}
	got := calls()
	neighbor, _ := findCall(got, http.MethodPost, "/api/v2/cmdb/router/bgp/neighbor")
	if !strings.Contains(neighbor.body, `"activate-evpn":"disable"`) {
		t.Fatalf("neighbor %#v", neighbor)
	}
	if _, ok := findCall(got, http.MethodPost, "/api/v2/cmdb/router/bgp/network"); ok {
		t.Fatal("classic session advertised a network")
	}
}

func TestFortiGateWithdrawRemovesServicesFirst(t *testing.T) {
	srv, calls := fgRecorder(t, func(path string) (string, bool) {
		if path == "/api/v2/cmdb/router/bgp" {
			return `{"results":{"network":[{"id":3,"prefix":"10.23.0.0 255.255.255.0"}]}}`, true
		}
		return "", false
	})
	defer srv.Close()
	err := Withdraw(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []ManagedNIC{{
		CRName: "fortigate-2-local", Name: "port2", Address: "10.23.0.1/24", Configure: true,
		Mode: "ebgp", Gateway: "10.23.0.254", Advertise: "10.23.0.0/24",
		Services: []ManagedService{{VirtualNetwork: "fg2-local", Interface: "vxlan208", EVI: 108}},
	}})
	if err != nil {
		t.Fatal(err)
	}
	var order []string
	for _, call := range calls() {
		if call.method == http.MethodDelete || call.method == http.MethodPut {
			order = append(order, call.method+" "+call.path)
		}
	}
	want := []string{
		"DELETE /api/v2/cmdb/system/vxlan/vxlan208",
		"DELETE /api/v2/cmdb/system/evpn/108",
		"DELETE /api/v2/cmdb/router/bgp/network/3",
		"DELETE /api/v2/cmdb/router/bgp/neighbor/10.23.0.254",
		"PUT /api/v2/cmdb/system/interface/port2",
	}
	if strings.Join(order, "\n") != strings.Join(want, "\n") {
		t.Fatalf("order\n%s", strings.Join(order, "\n"))
	}
}

func TestFortiGateSessionModeFromAS(t *testing.T) {
	body := map[string]any{"results": []any{
		map[string]any{"neighbor_ip": "10.23.0.254", "remote_as": float64(102), "state": "Established"},
		map[string]any{"neighbor_ip": "10.0.0.9", "remote_as": float64(65202), "state": "Idle"},
		map[string]any{"neighbor_ip": "10.0.0.10", "state": "Idle"},
	}}
	var modes []string
	for _, s := range fgBGP(body, 65202) {
		modes = append(modes, s.Mode)
	}
	if strings.Join(modes, ",") != "ebgp,ibgp," {
		t.Fatalf("modes %v", modes)
	}
	if got := fgBGP(body, 0)[0].Mode; got != "" {
		t.Fatalf("unknown local AS mode %q", got)
	}
}

func TestFortiGateRoleIsNotAZone(t *testing.T) {
	body := map[string]any{"results": []any{map[string]any{"name": "port2", "status": "up", "role": "lan", "ip": "10.21.0.1 255.255.255.0"}}}
	ifaces := fgInterfaces(body)
	if len(ifaces) != 1 || ifaces[0].Zone != "" {
		t.Fatalf("interfaces %+v", ifaces)
	}
}

func TestPortsAreDataPortsOnly(t *testing.T) {
	fg := map[string]any{"results": []any{
		map[string]any{"name": "port1", "type": "physical"},
		map[string]any{"name": "port2", "type": "physical"},
		map[string]any{"name": "port2.21", "type": "vlan"},
		map[string]any{"name": "vxlan200", "type": "vxlan"},
		map[string]any{"name": "ssl.root", "type": "tunnel"},
	}}
	if got := strings.Join(fgPorts(fg), ","); got != "port1,port2" {
		t.Fatalf("fortigate ports %s", got)
	}
	pan := []Iface{{Name: "ethernet1/1"}, {Name: "ethernet1/1.21"}, {Name: "loopback"}, {Name: "ethernet1/2"}, {Name: "ethernet1/1"}}
	if got := strings.Join(panPorts(pan), ","); got != "ethernet1/1,ethernet1/2" {
		t.Fatalf("palo alto ports %s", got)
	}
}

func TestPanTenantsReadsVsysEntries(t *testing.T) {
	body := `<response status="success"><result><vsys><entry name="vsys1"><zone><entry name="inside"/></zone></entry><entry name="vsys2"/></vsys></result></response>`
	got := strings.Join(panTenants(body), ",")
	if got != "vsys1,vsys2" {
		t.Fatalf("tenants %s", got)
	}
}
