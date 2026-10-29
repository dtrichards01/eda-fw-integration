package probe

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestGatewayFollowsThePrefixLength(t *testing.T) {
	cases := []struct{ prefix, gateway, host string }{
		{"10.31.1.1/24", "10.31.1.254", "10.31.1.1"},
		{"10.31.1.254/24", "10.31.1.253", "10.31.1.254"},
		{"10.31.11.2/30", "10.31.11.1", "10.31.11.2"},
		{"10.31.11.1/30", "10.31.11.2", "10.31.11.1"},
		{"10.31.11.0/31", "10.31.11.1", "10.31.11.0"},
		{"10.31.11.1/31", "10.31.11.0", "10.31.11.1"},
	}
	for _, c := range cases {
		gateway, host, err := Gateway(c.prefix)
		if err != nil || gateway != c.gateway || host != c.host {
			t.Errorf("Gateway(%s) = %s %s %v, want %s %s", c.prefix, gateway, host, err, c.gateway, c.host)
		}
	}
	for _, bad := range []string{"10.31.11.0/30", "10.31.11.3/30", "10.31.11.1/32"} {
		if _, _, err := Gateway(bad); err == nil {
			t.Errorf("Gateway(%s) accepted", bad)
		}
	}
}

func TestPaloAltoPoll(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Query().Get("type") {
		case "keygen":
			if r.URL.Query().Get("user") != "admin" {
				t.Errorf("user = %s", r.URL.Query().Get("user"))
			}
			_, _ = io.WriteString(w, `<response status="success"><result><key>abc</key></result></response>`)
		case "log":
			if r.URL.Query().Get("action") == "get" {
				_, _ = io.WriteString(w, `<response status="success"><result><log><logs><entry><receive_time>2026/10/03 10:00:00</receive_time><severity>informational</severity><opaque>commit succeeded</opaque></entry></logs></log></result></response>`)
				return
			}
			_, _ = io.WriteString(w, `<response status="success"><result><job>7</job></result></response>`)
		case "op":
			cmd := r.URL.Query().Get("cmd")
			switch {
			case strings.Contains(cmd, "<system>"):
				_, _ = io.WriteString(w, `<response status="success"><result><system><sw-version>11.2.3-h3</sw-version><serial>PAVM</serial><model>PA-VM</model></system></result></response>`)
			case strings.Contains(cmd, "interface"):
				_, _ = io.WriteString(w, `<response status="success"><result><hw><entry><name>ethernet1/1</name><state>up</state><ip>10.31.1.1/24</ip></entry></hw></result></response>`)
			case strings.Contains(cmd, "<bgp>"):
				_, _ = io.WriteString(w, `<response status="success"><result><entry peer="ethernet1-1"><status>Established</status><peer-address>10.31.1.254:179</peer-address><prefix-counter><entry afi-safi="ipv4"><incoming-total>0</incoming-total></entry></prefix-counter></entry></result></response>`)
			default:
				t.Errorf("cmd %s", cmd)
			}
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	got, err := Poll(context.Background(), Target{
		Vendor: "paloalto", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	if !got.APIOk || got.Version != "11.2.3-h3" || got.License != "not-required" {
		t.Fatalf("%+v", got)
	}
	if len(got.Ifaces) != 1 || got.Ifaces[0].Name != "ethernet1/1" || got.Ifaces[0].Oper != "up" {
		t.Fatalf("ifaces %+v", got.Ifaces)
	}
	if len(got.BGP) != 1 || got.BGP[0].Neighbor != "10.31.1.254" || got.BGP[0].State != "Established" {
		t.Fatalf("bgp %+v", got.BGP)
	}
	if len(got.Events) != 1 || got.Events[0].Message != "commit succeeded" {
		t.Fatalf("events %+v", got.Events)
	}
}

func TestFortiGatePoll(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/logincheck", func(w http.ResponseWriter, r *http.Request) {
		if err := r.ParseForm(); err != nil {
			t.Fatal(err)
		}
		if r.PostForm.Get("username") != "admin" || r.PostForm.Get("ajax") != "1" {
			t.Fatalf("form %+v", r.PostForm)
		}
		http.SetCookie(w, &http.Cookie{Name: "ccsrftoken_8443_abc", Value: `"tok"`})
		_, _ = io.WriteString(w, "1")
	})
	mux.HandleFunc("/api/v2/monitor/system/status", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-CSRFTOKEN") != "tok" {
			http.Error(w, "csrf", http.StatusForbidden)
			return
		}
		_, _ = io.WriteString(w, `{"results":{"version":"v7.6.0","serial":"FGVMEVQWMCL5NTBB","license_status":"licensed"}}`)
	})
	mux.HandleFunc("/api/v2/cmdb/system/interface", func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, `{"results":[{"name":"port2","ip":"10.21.0.1 255.255.255.0","status":"up"},{"name":"port3","ip":"0.0.0.0 0.0.0.0","status":"down"}]}`)
	})
	mux.HandleFunc("/api/v2/log/memory/event/system", func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, `{"results":[{"time":"03:21:30","level":"information","logdesc":"Admin login successful"}]}`)
	})
	srv := httptest.NewTLSServer(mux)
	defer srv.Close()

	got, err := Poll(context.Background(), Target{
		Vendor: "fortinet", URL: srv.URL, Username: "admin", Password: "secret", Insecure: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	if !got.APIOk || got.Serial != "FGVMEVQWMCL5NTBB" || got.License != "licensed" {
		t.Fatalf("%+v", got)
	}
	if len(got.Ifaces) != 2 || got.Ifaces[0].Address != "10.21.0.1/24" || got.Ifaces[1].Address != "" {
		t.Fatalf("ifaces %+v", got.Ifaces)
	}
	if len(got.Events) != 1 || got.Events[0].Message != "Admin login successful" {
		t.Fatalf("events %+v", got.Events)
	}
}

func TestFgEventsSkipsCollectorSessions(t *testing.T) {
	body := map[string]any{"results": []any{
		map[string]any{"action": "login", "user": "admin", "logdesc": "Admin login successful", "msg": "Administrator admin logged in successfully from https(100.124.186.52)"},
		map[string]any{"action": "logout", "user": "admin", "logdesc": "Admin logout successful", "msg": "Administrator admin timed out on https(100.124.186.52)"},
		map[string]any{"action": "perf-stats", "msg": "Performance statistics: average CPU: 1"},
		map[string]any{"action": "login", "user": "ops", "msg": "Administrator ops logged in successfully from ssh(10.0.0.1)"},
		map[string]any{"action": "interface-stat-change", "msg": "Interface port3 is down"},
	}}
	got := fgEvents(body, "admin")
	if len(got) != 2 || got[0].Message != "Administrator ops logged in successfully from ssh(10.0.0.1)" || got[1].Message != "Interface port3 is down" {
		t.Fatalf("events %+v", got)
	}
}

func TestPanEventsSkipsCollectorLogins(t *testing.T) {
	body := `<response status="success"><result><log><logs>` +
		`<entry><receive_time>2026/10/29 01:53:52</receive_time><subtype>general</subtype><eventid>general</eventid><severity>informational</severity><opaque>User admin logged in via Web from 100.124.186.52 using https</opaque></entry>` +
		`<entry><receive_time>2026/10/29 01:53:52</receive_time><subtype>auth</subtype><eventid>auth-success</eventid><severity>informational</severity><opaque>authenticated for user 'admin'.   From: 100.124.186.52.</opaque></entry>` +
		`<entry><receive_time>2026/10/29 01:50:00</receive_time><subtype>general</subtype><eventid>general</eventid><severity>informational</severity><opaque>User ops logged in via Web from 10.0.0.1 using https</opaque></entry>` +
		`<entry><receive_time>2026/10/29 01:40:00</receive_time><subtype>state</subtype><eventid>link-change</eventid><severity>low</severity><opaque>Port ethernet1/2: Down</opaque></entry>` +
		`</logs></log></result></response>`
	got := panEvents(body, "admin")
	if len(got) != 2 || got[0].Message != "User ops logged in via Web from 10.0.0.1 using https" || got[1].Message != "Port ethernet1/2: Down" {
		t.Fatalf("events %+v", got)
	}
}

func TestPollWithoutCredentials(t *testing.T) {
	hit := false
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hit = true
	}))
	defer srv.Close()
	got, err := Poll(context.Background(), Target{Vendor: "fortinet", URL: srv.URL, Insecure: true})
	if err != nil {
		t.Fatal(err)
	}
	if hit || got.Reachable || got.APIOk || got.Attempted || got.Message != "API credentials required" {
		t.Fatalf("hit %v result %+v", hit, got)
	}
}

func TestFgAddress(t *testing.T) {
	if got := fgAddress("10.22.0.1 255.255.255.0"); got != "10.22.0.1/24" {
		t.Fatal(got)
	}
}
