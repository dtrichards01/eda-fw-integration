package probe

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestFortiGateApplySkipsMatchingInterface(t *testing.T) {
	puts := 0
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/logincheck":
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
		case r.URL.Path == "/api/v2/cmdb/system/interface" && r.Method == http.MethodGet:
			_, _ = io.WriteString(w, `{"results":[{"name":"port2","ip":"10.21.0.1 255.255.255.0","status":"up","allowaccess":"ping"}]}`)
		default:
			puts++
			http.Error(w, "unexpected "+r.Method+" "+r.URL.Path, http.StatusBadRequest)
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "port2", Address: "10.21.0.1/24", AllowPing: true, Enabled: true}})
	if err != nil {
		t.Fatal(err)
	}
	if puts != 0 {
		t.Fatalf("writes %d", puts)
	}
}

func TestFortiGateApplyUpdatesAddress(t *testing.T) {
	var body string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/logincheck":
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
		case r.URL.Path == "/api/v2/cmdb/system/interface" && r.Method == http.MethodGet:
			_, _ = io.WriteString(w, `{"results":[{"name":"port3","ip":"0.0.0.0 0.0.0.0","status":"down","allowaccess":""}]}`)
		case r.URL.Path == "/api/v2/cmdb/system/interface/port3" && r.Method == http.MethodPut:
			if r.Header.Get("X-CSRFTOKEN") != "tok" {
				http.Error(w, "csrf", http.StatusForbidden)
				return
			}
			buf, _ := io.ReadAll(r.Body)
			body = string(buf)
			_, _ = io.WriteString(w, `{"status":"success"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "port3", Address: "10.22.0.1/24", AllowPing: true, Enabled: true}})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(body, `"ip":"10.22.0.1 255.255.255.0"`) || !strings.Contains(body, `"allowaccess":"ping"`) {
		t.Fatalf("body %s", body)
	}
}

func TestPaloAltoApplyCommitsNewInterface(t *testing.T) {
	sets := 0
	commits := 0
	var ipElement string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			if q.Get("action") == "get" {
				_, _ = io.WriteString(w, `<response status="success"><result/></response>`)
				return
			}
			sets++
			if strings.HasSuffix(q.Get("xpath"), "/layer3/ip") {
				ipElement = q.Get("element")
			}
			if !strings.Contains(q.Get("xpath"), "ethernet1/1") && !strings.Contains(q.Get("element"), "ethernet1/1") && !strings.Contains(q.Get("xpath"), "eda-ping") {
				t.Errorf("set xpath %s element %s", q.Get("xpath"), q.Get("element"))
			}
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		case "commit":
			commits++
			_, _ = io.WriteString(w, `<response status="success"><result><job>6</job></result></response>`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "ethernet1/1", Address: "10.31.1.1/24", Zone: "inside", AllowPing: true, Enabled: true}})
	if err != nil {
		t.Fatal(err)
	}
	if sets == 0 || commits != 1 || ipElement != `<entry name="10.31.1.1/24"/>` {
		t.Fatalf("sets %d commits %d ip %s", sets, commits, ipElement)
	}
}

func TestPaloAltoWaitsForAQueuedCommit(t *testing.T) {
	writes := 0
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "op":
			_, _ = io.WriteString(w, `<response status="success"><result><job><id>7</id><type>Commit</type><status>PEND</status></job></result></response>`)
		default:
			writes++
			_, _ = io.WriteString(w, `<response status="success"><result/></response>`)
		}
	}))
	defer srv.Close()
	target := Target{Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true}
	err := Apply(context.Background(), target, []Desired{{Name: "ethernet1/1", Address: "10.31.11.2/30", Enabled: true}})
	if !errors.Is(err, ErrCommitQueued) {
		t.Fatalf("apply err %v", err)
	}
	err = ApplySessions(context.Background(), target, []SessionConfig{{
		Mode: "ebgp", LocalAS: 65011, PeerAS: 65100, Gateway: "10.31.11.1", Interface: "ethernet1/1", LocalPrefix: "10.31.11.2/30",
	}})
	if !errors.Is(err, ErrCommitQueued) || writes != 0 {
		t.Fatalf("sessions err %v writes %d", err, writes)
	}
}

func TestPaloAltoLeavesSomeoneElsesPendingChanges(t *testing.T) {
	commits := 0
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "op":
			if strings.Contains(q.Get("cmd"), "pending-changes") {
				_, _ = io.WriteString(w, `<response status="success"><result>yes</result></response>`)
				return
			}
			_, _ = io.WriteString(w, `<response status="success"><result/></response>`)
		case "config":
			_, _ = io.WriteString(w, `<response status="success"><result><entry name="10.31.11.2/30"/></result></response>`)
		case "commit":
			commits++
			_, _ = io.WriteString(w, `<response status="success"><result><job>8</job></result></response>`)
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "ethernet1/1", Address: "10.31.11.2/30", Enabled: true}})
	if err != nil || commits != 0 {
		t.Fatalf("an operator's uncommitted edit was committed: err %v commits %d", err, commits)
	}
}

func TestPaloAltoRetriesItsOwnFailedCommit(t *testing.T) {
	commits, fail := 0, true
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "op":
			if strings.Contains(q.Get("cmd"), "pending-changes") {
				_, _ = io.WriteString(w, `<response status="success"><result>yes</result></response>`)
				return
			}
			_, _ = io.WriteString(w, `<response status="success"><result/></response>`)
		case "config":
			_, _ = io.WriteString(w, `<response status="success"><result/></response>`)
		case "commit":
			commits++
			if fail {
				_, _ = io.WriteString(w, `<response status="error"><msg><line>busy</line></msg></response>`)
				return
			}
			_, _ = io.WriteString(w, `<response status="success"><result><job>9</job></result></response>`)
		}
	}))
	defer srv.Close()
	target := Target{Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true}
	want := []Desired{{Name: "ethernet1/1", Address: "10.31.11.2/30", Enabled: true}}
	if err := Apply(context.Background(), target, want); err == nil || commits != 1 {
		t.Fatalf("first poll: err %v commits %d", err, commits)
	}
	fail = false
	if err := panCommitChanges(context.Background(), &http.Client{Transport: srv.Client().Transport}, target, "abc", false); err != nil || commits != 2 {
		t.Fatalf("retry: err %v commits %d", err, commits)
	}
	if err := panCommitChanges(context.Background(), &http.Client{Transport: srv.Client().Transport}, target, "abc", false); err != nil || commits != 2 {
		t.Fatalf("after a good commit nothing more is committed: err %v commits %d", err, commits)
	}
}

func TestPaloAltoApplySkipsExistingInterface(t *testing.T) {
	commits := 0
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			_, _ = io.WriteString(w, `<response status="success"><result><member>ethernet1/2</member><entry name="10.31.2.1/24"/><interface-management-profile>eda-ping</interface-management-profile></result></response>`)
		case "commit":
			commits++
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "ethernet1/2", Address: "10.31.2.1/24", Zone: "outside", AllowPing: true, Enabled: true}})
	if err != nil {
		t.Fatal(err)
	}
	if commits != 0 {
		t.Fatalf("commits %d", commits)
	}
}

func TestPaloAltoApplyRemovesPingWhenUnset(t *testing.T) {
	var deleted string
	var setElement string
	commits := 0
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			if q.Get("action") == "get" {
				_, _ = io.WriteString(w, `<response status="success"><result><member>ethernet1/1</member><entry name="10.31.1.1/24"/><interface-management-profile>eda-ping</interface-management-profile></result></response>`)
				return
			}
			if q.Get("action") == "delete" {
				deleted += " " + q.Get("xpath")
			} else {
				setElement += " " + q.Get("element")
			}
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		case "commit":
			commits++
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "ethernet1/1", Address: "10.31.1.1/24", Zone: "inside", Enabled: true}})
	if err != nil {
		t.Fatal(err)
	}
	if commits != 1 || !strings.Contains(deleted, "interface-management-profile") || !strings.Contains(deleted, "eda-ping") || strings.Contains(setElement, "eda-ping") {
		t.Fatalf("commits %d deleted %s set %s", commits, deleted, setElement)
	}
}

func TestPanSuccessAcceptsSingleQuotes(t *testing.T) {
	if !panSuccess(`<response status = 'success'><result><key>abc</key></result></response>`) {
		t.Fatal("single quoted success")
	}
}

func TestPaloAltoSessionSetsEBGP(t *testing.T) {
	var element string
	commits := 0
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			if q.Get("action") == "get" {
				_, _ = io.WriteString(w, `<response status="success"><result/></response>`)
				return
			}
			element += q.Get("element")
			if strings.Contains(q.Get("element"), "0.0.0.0") || strings.Contains(q.Get("element"), "default-originate") {
				t.Errorf("default route in %s", q.Get("element"))
			}
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		case "commit":
			commits++
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := ApplySessions(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []SessionConfig{{
		Mode: "ebgp", LocalAS: 65001, PeerAS: 65100, Neighbor: "10.31.1.1",
		Gateway: "10.31.1.254", Interface: "ethernet1/1", LocalPrefix: "10.31.1.1/24",
	}})
	if err != nil {
		t.Fatal(err)
	}
	if commits != 1 || !strings.Contains(element, "<local-as>65100</local-as>") || !strings.Contains(element, "<peer-as>65001</peer-as>") || !strings.Contains(element, "10.31.1.254") {
		t.Fatalf("commits %d element %s", commits, element)
	}
}

func TestPaloAltoApplySetsVLANSubinterface(t *testing.T) {
	var xpath, element string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			if q.Get("action") == "get" {
				_, _ = io.WriteString(w, `<response status="success"><result/></response>`)
				return
			}
			if strings.Contains(q.Get("xpath"), "units/entry") {
				xpath += " " + q.Get("xpath")
				element += " " + q.Get("element")
			}
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		case "commit":
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "ethernet1/1", Address: "10.31.1.1/24", Zone: "inside", Vlan: 21, AllowPing: true, Enabled: true}})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(xpath, "entry[@name='ethernet1/1.21']") || !strings.Contains(xpath, "/ip") || !strings.Contains(element, "<tag>21</tag>") || !strings.Contains(element, `entry name="10.31.1.1/24"`) || !strings.Contains(element, "eda-ping") {
		t.Fatalf("xpath %s element %s", xpath, element)
	}
}

func TestFortiGateApplyCreatesVLAN(t *testing.T) {
	var body string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/logincheck":
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
		case r.URL.Path == "/api/v2/cmdb/system/interface" && r.Method == http.MethodGet:
			_, _ = io.WriteString(w, `{"results":[{"name":"port2","ip":"0.0.0.0 0.0.0.0","status":"up"}]}`)
		case r.URL.Path == "/api/v2/cmdb/system/interface" && r.Method == http.MethodPost:
			buf, _ := io.ReadAll(r.Body)
			body = string(buf)
			_, _ = io.WriteString(w, `{"status":"success"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Apply(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []Desired{{Name: "port2", Address: "10.21.0.1/24", Vlan: 21, AllowPing: true, Enabled: true}})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(body, `"name":"port2.21"`) || !strings.Contains(body, `"vlanid":21`) || !strings.Contains(body, `"interface":"port2"`) || !strings.Contains(body, `"type":"vlan"`) {
		t.Fatalf("body %s", body)
	}
}

func TestFortiGateSessionSetsEBGP(t *testing.T) {
	var putBody, postBody, putQuery, postQuery string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/logincheck":
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
		case r.URL.Path == "/api/v2/cmdb/router/bgp" && r.Method == http.MethodGet:
			if r.URL.RawQuery != "vdom=customer" {
				t.Errorf("bgp query %s", r.URL.RawQuery)
			}
			_, _ = io.WriteString(w, `{"results":{"as":0,"router-id":""}}`)
		case r.URL.Path == "/api/v2/cmdb/router/bgp" && r.Method == http.MethodPut:
			buf, _ := io.ReadAll(r.Body)
			putBody = string(buf)
			putQuery = r.URL.RawQuery
			_, _ = io.WriteString(w, `{"status":"success"}`)
		case r.URL.Path == "/api/v2/cmdb/router/bgp/neighbor" && r.Method == http.MethodPost:
			buf, _ := io.ReadAll(r.Body)
			postBody = string(buf)
			postQuery = r.URL.RawQuery
			_, _ = io.WriteString(w, `{"status":"success"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := ApplySessions(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []SessionConfig{{
		Mode: "ebgp", LocalAS: 65001, PeerAS: 65201, Neighbor: "10.21.0.1",
		Gateway: "10.21.0.254", Interface: "port2", LocalPrefix: "10.21.0.1/24",
		Tenant: "customer", EVPN: true,
	}})
	if err != nil {
		t.Fatal(err)
	}
	if putQuery != "vdom=customer" || postQuery != "vdom=customer" {
		t.Fatalf("queries put %s post %s", putQuery, postQuery)
	}
	if strings.Contains(putBody, "port2") || strings.Contains(putBody, "0.0.0.0") || !strings.Contains(putBody, `"as":65201`) || !strings.Contains(putBody, `"router-id":"10.21.0.1"`) {
		t.Fatalf("put %s", putBody)
	}
	if !strings.Contains(postBody, `"ip":"10.21.0.254"`) || !strings.Contains(postBody, `"remote-as":65001`) || !strings.Contains(postBody, `"interface":"port2"`) || !strings.Contains(postBody, `"activate-evpn":"enable"`) || strings.Contains(postBody, "default-originate") {
		t.Fatalf("post %s", postBody)
	}
}

func TestFortiGateWithdrawRemovesNeighborAndAddress(t *testing.T) {
	deleted := ""
	var cleared string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/logincheck":
			http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
		case r.URL.Path == "/api/v2/cmdb/router/bgp/neighbor/10.21.0.254" && r.Method == http.MethodDelete:
			deleted = r.URL.RawQuery
			_, _ = io.WriteString(w, `{"status":"success"}`)
		case r.URL.Path == "/api/v2/cmdb/system/interface/port2" && r.Method == http.MethodPut:
			buf, _ := io.ReadAll(r.Body)
			cleared = string(buf) + " " + r.URL.RawQuery
			_, _ = io.WriteString(w, `{"status":"success"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Withdraw(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []ManagedNIC{{
		CRName: "fg-inside", Name: "port2", Address: "10.21.0.1/24", Tenant: "customer",
		Configure: true, Mode: "ebgp", Gateway: "10.21.0.254",
	}})
	if err != nil {
		t.Fatal(err)
	}
	if deleted != "vdom=customer" || !strings.Contains(cleared, `"ip":"0.0.0.0 0.0.0.0"`) || !strings.Contains(cleared, "vdom=customer") {
		t.Fatalf("deleted %s cleared %s", deleted, cleared)
	}
}

func TestPaloAltoWithdrawDeletesPeerAndAddress(t *testing.T) {
	var xpaths []string
	commits := 0
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			if q.Get("action") != "delete" {
				t.Errorf("action %s", q.Get("action"))
			}
			xpaths = append(xpaths, q.Get("xpath"))
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		case "commit":
			commits++
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Withdraw(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []ManagedNIC{{
		CRName: "pan-inside", Name: "ethernet1/1", Address: "10.31.1.1/24", Zone: "inside",
		Tenant: "vsys1", Configure: true, Mode: "ebgp", Gateway: "10.31.1.254",
	}})
	if err != nil {
		t.Fatal(err)
	}
	joined := strings.Join(xpaths, "\n")
	if commits != 1 || !strings.Contains(joined, "peer/entry[@name='ethernet1-1']") || !strings.Contains(joined, "entry[@name='10.31.1.1/24']") || !strings.Contains(joined, "member[text()='ethernet1/1']") {
		t.Fatalf("commits %d xpaths %s", commits, joined)
	}
	if strings.Contains(joined, "/vsys/entry[@name='vsys1']/network/virtual-router") {
		t.Fatalf("vsys1 bgp path %s", joined)
	}
}

func TestPaloAltoWithdrawRemovesOnlyTheStaleAddressAndPeer(t *testing.T) {
	var xpaths []string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch q.Get("type") {
		case "keygen":
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "config":
			xpaths = append(xpaths, q.Get("xpath"))
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		case "commit":
			_, _ = io.WriteString(w, `<response status="success"></response>`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	err := Withdraw(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	}, []ManagedNIC{{
		CRName: "palo-alto-inside", Name: "ethernet1/1", Tenant: "vsys1",
		StaleAddress: "10.31.1.1/24", StaleGateway: "10.31.1.254",
	}})
	if err != nil {
		t.Fatal(err)
	}
	joined := strings.Join(xpaths, "\n")
	if !strings.Contains(joined, "entry[@name='ethernet1/1']/layer3/ip/entry[@name='10.31.1.1/24']") || !strings.Contains(joined, "peer/entry[@name='10-31-1-254']") {
		t.Fatalf("xpaths %s", joined)
	}
	if strings.Contains(joined, "peer/entry[@name='ethernet1-1']") || strings.Contains(joined, "zone") {
		t.Fatalf("withdraw touched the live interface: %s", joined)
	}
}
