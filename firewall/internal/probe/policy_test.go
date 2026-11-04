package probe

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
)

func TestPanConfigVersionIsTheHighestAuditEntry(t *testing.T) {
	raw, err := os.ReadFile("../policy/testdata/pan/rev-config-audit.xml")
	if err != nil {
		t.Fatal(err)
	}
	if got := PanConfigVersion(string(raw)); got != "19" {
		t.Fatalf("version %q", got)
	}
	if got := PanConfigVersion(`<response status="success"><result></result></response>`); got != "" {
		t.Fatalf("no audit entries gives no version, got %q", got)
	}
}

func TestUnreachableErrorDoesNotCarryTheCredential(t *testing.T) {
	srv := httptest.NewServer(http.NotFoundHandler())
	srv.Close()
	q := url.Values{}
	q.Set("type", "keygen")
	q.Set("password", "s3cret-value")
	_, err := panGet(context.Background(), srv.Client(), srv.URL, q)
	if err == nil || strings.Contains(err.Error(), "s3cret-value") || strings.Contains(err.Error(), "password") {
		t.Fatalf("error %v", err)
	}
}

func TestPanInterfaceAllMergesStateWithRunningAddressAndZone(t *testing.T) {
	raw, err := os.ReadFile("testdata/pan-interface-all.xml")
	if err != nil {
		t.Fatal(err)
	}
	ifaces := panInterfaces(string(raw))
	if len(ifaces) != 2 {
		t.Fatalf("got %+v", ifaces)
	}
	got := ifaces[0]
	if got.Name != "ethernet1/1" || got.Oper != "up" || got.Address != "10.31.11.2/30" || got.Zone != "inside" {
		t.Fatalf("got %+v", got)
	}
	if ports := panPorts(ifaces); len(ports) != 2 {
		t.Fatalf("ports %v", ports)
	}
}

func TestPanJobParsesStatusResultAndFailureDetail(t *testing.T) {
	body := `<response status="success"><result><job><id>4301</id><type>Commit</type><status>FIN</status>` +
		`<result>FAIL</result><details><line>zone inside is invalid</line></details></job></result></response>`
	job := parsePanJob("4301", body)
	if job.Status != "FIN" || job.Result != "FAIL" || !strings.Contains(job.Detail, "zone inside is invalid") {
		t.Fatalf("got %+v", job)
	}
	ok := parsePanJob("4302", `<response status="success"><result><job><status>ACT</status><result>PEND</result></job></result></response>`)
	if ok.Status != "ACT" || ok.Result != "PEND" || ok.Detail != "" {
		t.Fatalf("got %+v", ok)
	}
}

func TestCommitReportsTheJobToOnCommit(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`<response status="success"><result><msg>queued</msg><job>4303</job></result></response>`))
	}))
	defer srv.Close()
	got := ""
	target := Target{Vendor: "paloalto", URL: srv.URL, Insecure: true, OnCommit: func(job string) { got = job }}
	client, err := apiClient(target)
	if err != nil {
		t.Fatal(err)
	}
	if err := panCommitChanges(context.Background(), client, target, "k", true); err != nil {
		t.Fatal(err)
	}
	if got != "4303" {
		t.Fatalf("OnCommit got %q", got)
	}
}

func TestPolicyReadRejectsAnUnsafeVsys(t *testing.T) {
	_, err := ReadPaloAltoPolicy(context.Background(), Target{Vendor: "paloalto", URL: "https://192.0.2.1", Username: "u", Password: "p"}, "vsys1']/x")
	if err == nil {
		t.Fatal("want an error for a vsys with quotes")
	}
}
