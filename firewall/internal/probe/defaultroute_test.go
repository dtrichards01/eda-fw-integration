package probe

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

const labVR = `<response status="success"><result><entry name="default"><protocol><bgp><enable>yes</enable>` +
	`<local-as>65100</local-as><peer-group><entry name="eda"><type><ebgp><remove-private-as>no</remove-private-as></ebgp></type><peer>` +
	`<entry name="ethernet1-1"><peer-as>65011</peer-as><peer-address><ip>10.31.11.1</ip></peer-address></entry>` +
	`<entry name="ethernet1-2"><peer-as>65012</peer-as><peer-address><ip>10.31.12.1</ip></peer-address></entry>` +
	`</peer></entry></peer-group></bgp></protocol><interface><member>ethernet1/1</member><member>ethernet1/2</member></interface></entry></result></response>`

const defaultVR = `<response status="success"><result><entry name="default"><routing-table><ip><static-route><entry name="eda-default">` +
	`<destination>0.0.0.0/0</destination><nexthop><ip-address>10.31.12.1</ip-address></nexthop></entry></static-route></ip></routing-table>` +
	`<protocol><redist-profile><entry name="eda-default"><priority>1</priority></entry></redist-profile><bgp>` +
	`<allow-redist-default-route>yes</allow-redist-default-route><redist-rules><entry name="eda-default"><enable>yes</enable></entry></redist-rules>` +
	`<peer-group><entry name="eda"><peer><entry name="ethernet1-2"><peer-address><ip>10.31.12.1</ip></peer-address></entry></peer></entry>` +
	`<entry name="eda-default"><peer><entry name="ethernet1-1"><peer-address><ip>10.31.11.1</ip></peer-address></entry></peer></entry></peer-group>` +
	`<policy><export><rules><entry name="eda-default-deny"/><entry name="eda-default-allow"/></rules></export></policy></bgp></protocol>` +
	`<interface><member>ethernet1/1</member><member>ethernet1/2</member></interface></entry></result></response>`

type panFake struct {
	vr, profiles, ifaces, ribOut string
	writes                       []string
	commits                      int
}

func (p *panFake) server(t *testing.T) *httptest.Server {
	return httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		ok := `<response status="success"><result/></response>`
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			xpath := q.Get("xpath")
			if q.Get("action") == "get" {
				switch {
				case strings.HasSuffix(xpath, "/network/virtual-router/entry[@name='default']"):
					_, _ = io.WriteString(w, p.vr)
				case strings.HasSuffix(xpath, "interface-management-profile"):
					_, _ = io.WriteString(w, p.profiles)
				case strings.HasSuffix(xpath, "/network/interface"):
					_, _ = io.WriteString(w, p.ifaces)
				default:
					_, _ = io.WriteString(w, ok)
				}
				return
			}
			p.writes = append(p.writes, q.Get("action")+" "+xpath+" "+q.Get("element"))
			_, _ = io.WriteString(w, ok)
		case "op":
			cmd := q.Get("cmd")
			switch {
			case strings.Contains(cmd, "rib-out"):
				_, _ = io.WriteString(w, `<response status="success"><result>`+p.ribOut+`</result></response>`)
			default:
				_, _ = io.WriteString(w, ok)
			}
		case "commit":
			p.commits++
			_, _ = io.WriteString(w, `<response status="success"><result><job>7</job></result></response>`)
		default:
			t.Errorf("unexpected %s", r.URL.RawQuery)
		}
	}))
}

func panTarget(url string) Target {
	return Target{Vendor: "paloalto", URL: url, Username: "admin", Password: "secret", Insecure: true}
}

var insideNIC = DefaultNIC{CRName: "palo-alto-inside", Mode: DefaultFirewallBGP, Interface: "ethernet1/1",
	LocalPrefix: "10.31.11.2/30", Gateway: "10.31.11.1", LocalAS: 65011, NextHop: "10.31.12.1"}

func writesMatching(writes []string, prefix, fragment string) int {
	n := 0
	for _, w := range writes {
		if strings.HasPrefix(w, prefix) && strings.Contains(w, fragment) {
			n++
		}
	}
	return n
}

func TestPaloAltoFirewallBGPDefaultGoesToThatPeerOnly(t *testing.T) {
	fake := &panFake{vr: labVR, profiles: `<response status="success"><result><entry name="eda-ping"><ping>yes</ping></entry></result></response>`,
		ribOut: `<entry><prefix>0.0.0.0/0</prefix><peer>ethernet1-1</peer></entry>`}
	srv := fake.server(t)
	defer srv.Close()
	got := Defaults(context.Background(), panTarget(srv.URL), []DefaultNIC{insideNIC}, []DefaultNIC{insideNIC}, true)
	if got["palo-alto-inside"].State != DefaultAdvertised {
		t.Fatalf("%+v", got)
	}
	for _, want := range [][2]string{
		{"set", "static-route/entry[@name='eda-default'] <destination>0.0.0.0/0</destination><nexthop><ip-address>10.31.12.1"},
		{"set", "redist-profile/entry[@name='eda-default']"},
		{"set", "<allow-redist-default-route>yes"},
		{"set", "redist-rules/entry[@name='eda-default']"},
		{"delete", "peer-group/entry[@name='eda']/peer/entry[@name='ethernet1-1']"},
		{"set", "peer-group/entry[@name='eda-default']/peer/entry[@name='ethernet1-1'] <enable>yes</enable><peer-as>65011</peer-as>"},
		{"set", "rules/entry[@name='eda-default-deny'] <enable>yes</enable><used-by><member>eda</member></used-by>"},
		{"set", "rules/entry[@name='eda-default-allow']"},
	} {
		if writesMatching(fake.writes, want[0], want[1]) != 1 {
			t.Errorf("want one %s %s in %v", want[0], want[1], fake.writes)
		}
	}
	if writesMatching(fake.writes, "", "ethernet1-2") != 0 {
		t.Errorf("outside peer touched: %v", fake.writes)
	}
	if fake.commits != 1 {
		t.Fatalf("commits %d", fake.commits)
	}
}

func TestPaloAltoAlreadyAdvertisingWritesNothing(t *testing.T) {
	fake := &panFake{vr: defaultVR, ribOut: `<entry><prefix>0.0.0.0/0</prefix><peer>ethernet1-1</peer></entry>`}
	srv := fake.server(t)
	defer srv.Close()
	got := Defaults(context.Background(), panTarget(srv.URL), []DefaultNIC{insideNIC}, []DefaultNIC{insideNIC}, true)
	if got["palo-alto-inside"].State != DefaultAdvertised || len(fake.writes) != 0 || fake.commits != 0 {
		t.Fatalf("%+v writes %v commits %d", got, fake.writes, fake.commits)
	}
}

func TestPaloAltoManagementInTheVirtualRouterBlocks(t *testing.T) {
	fake := &panFake{vr: labVR,
		profiles: `<response status="success"><result><entry name="mgmt"><https>yes</https><ping>yes</ping></entry></result></response>`,
		ifaces:   `<response status="success"><result><entry name="ethernet1/1"><layer3><interface-management-profile>mgmt</interface-management-profile></layer3></entry></result></response>`}
	srv := fake.server(t)
	defer srv.Close()
	got := Defaults(context.Background(), panTarget(srv.URL), []DefaultNIC{insideNIC}, []DefaultNIC{insideNIC}, true)
	r := got["palo-alto-inside"]
	if r.State != DefaultBlocked || !strings.HasPrefix(r.Detail, "MANAGEMENT_IN_VIRTUAL_ROUTER: ethernet1/1 (mgmt: https)") {
		t.Fatalf("%+v", r)
	}
	if len(fake.writes) != 0 {
		t.Fatalf("writes %v", fake.writes)
	}
}

func TestPaloAltoDefaultIsRemovedAndThePeerReturns(t *testing.T) {
	fake := &panFake{vr: defaultVR}
	srv := fake.server(t)
	defer srv.Close()
	got := Defaults(context.Background(), panTarget(srv.URL), nil, []DefaultNIC{insideNIC}, true)
	if len(got) != 0 {
		t.Fatalf("%+v", got)
	}
	for _, want := range [][2]string{
		{"delete", "peer-group/entry[@name='eda-default']/peer/entry[@name='ethernet1-1']"},
		{"set", "peer-group/entry[@name='eda']/peer/entry[@name='ethernet1-1'] <enable>yes</enable><peer-as>65011</peer-as>"},
		{"delete", "static-route/entry[@name='eda-default']"},
		{"delete", "redist-profile/entry[@name='eda-default']"},
		{"delete", "rules/entry[@name='eda-default-deny']"},
		{"delete", "/allow-redist-default-route"},
	} {
		if writesMatching(fake.writes, want[0], want[1]) != 1 {
			t.Errorf("want one %s %s in %v", want[0], want[1], fake.writes)
		}
	}
	if fake.commits != 1 {
		t.Fatalf("commits %d", fake.commits)
	}
}

func TestPaloAltoWithoutDefaultsReadsOnly(t *testing.T) {
	fake := &panFake{vr: labVR}
	srv := fake.server(t)
	defer srv.Close()
	Defaults(context.Background(), panTarget(srv.URL), nil, []DefaultNIC{insideNIC}, true)
	if len(fake.writes) != 0 || fake.commits != 0 {
		t.Fatalf("writes %v commits %d", fake.writes, fake.commits)
	}
}

func fortiFake(t *testing.T, route string) *httptest.Server {
	return httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/logincheck":
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
		case "/api/v2/cmdb/system/global":
			_, _ = io.WriteString(w, `{"results":{"management-vdom":"root"}}`)
		case "/api/v2/cmdb/system/interface":
			_, _ = io.WriteString(w, `{"results":[{"name":"port1","vdom":"root","allowaccess":"ping https ssh"},{"name":"port2","vdom":"root","allowaccess":"ping"}]}`)
		case "/api/v2/monitor/router/ipv4":
			_, _ = io.WriteString(w, route)
		default:
			if r.Method != http.MethodGet {
				t.Errorf("FortiGate write %s %s", r.Method, r.URL.Path)
			}
			http.NotFound(w, r)
		}
	}))
}

func TestFortiGateManagementVDOMBlocksTheBGPDefault(t *testing.T) {
	srv := fortiFake(t, `{"results":[]}`)
	defer srv.Close()
	got := Defaults(context.Background(), Target{Vendor: "fortinet", URL: srv.URL, Username: "a", Password: "b", Insecure: true},
		[]DefaultNIC{{CRName: "fortigate-inside", Mode: DefaultFirewallBGP, Interface: "port2"}}, nil, true)
	r := got["fortigate-inside"]
	if r.State != DefaultBlocked || !strings.HasPrefix(r.Detail, "MANAGEMENT_VDOM: VDOM root") {
		t.Fatalf("%+v", r)
	}
}

func TestFortiGateStaticDefaultWarnsWhenItLeavesThroughManagement(t *testing.T) {
	srv := fortiFake(t, `{"results":[{"ip_mask":"10.21.11.0/30","interface":"port2"},{"ip_mask":"0.0.0.0/0","interface":"port1"}]}`)
	defer srv.Close()
	got := Defaults(context.Background(), Target{Vendor: "fortinet", URL: srv.URL, Username: "a", Password: "b", Insecure: true},
		[]DefaultNIC{{CRName: "fortigate-inside", Mode: DefaultFabricStatic, Interface: "port2"}}, nil, true)
	r := got["fortigate-inside"]
	if r.State != DefaultWarning || !strings.Contains(r.Detail, "DEFAULT_EXITS_VIA_MANAGEMENT: VDOM root sends its default out port1, which allows https,ssh") {
		t.Fatalf("%+v", r)
	}
}
