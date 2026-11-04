package main

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"github.com/eda-labs/firewall/internal/edkstore"
	"github.com/eda-labs/firewall/internal/policy"
)

func storedReport(t *testing.T, rep policy.Report) map[string]any {
	t.Helper()
	raw, _ := json.Marshal(rep)
	out := map[string]any{}
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func TestStaleReadKeepsTheLastGoodRules(t *testing.T) {
	good := policy.Report{
		SourceHealth: policy.SourceOK, LastSuccessfulRev: "19", CorrelationID: "fwpol-a",
		Summary: policy.Summary{Rules: 11, Exported: 9},
		Rules:   []policy.RuleResult{{Name: "EDA-RED-to-GREEN-DENY", Classification: policy.Unsupported}},
	}
	next := policy.Report{SourceHealth: policy.SourceUnavailable, Message: "policy read: keygen failed"}
	carryLastGood(&next, storedReport(t, good))
	if len(next.Rules) != 1 || next.Summary.Exported != 9 || next.LastSuccessfulRev != "19" || next.CorrelationID != "fwpol-a" {
		t.Fatalf("%+v", next)
	}
	if next.SourceHealth != policy.SourceUnavailable {
		t.Fatal("health must still say the source is unavailable")
	}
}

func TestGoodReadRecordsItsRevision(t *testing.T) {
	rep := policy.Report{SourceHealth: policy.SourceOK, Snapshot: policy.Snapshot{PolicyRevision: "20"}}
	carryLastGood(&rep, nil)
	if rep.LastSuccessfulRev != "20" {
		t.Fatalf("%+v", rep)
	}
}

func deriveReport() policy.Report {
	return policy.Report{Firewall: "palo-alto", SourceHealth: policy.SourceOK, Derived: &policy.Derived{Hash: "h1"}}
}

func TestGenerationNeedsTheFirewallFlag(t *testing.T) {
	rep := deriveReport()
	setGeneration(&rep, &edkstore.Firewall{Name: "palo-alto"}, nil, time.Now())
	if rep.Generation != policy.GenerationDisabled || len(rep.Reasons) != 1 || rep.Derived == nil {
		t.Fatalf("disabled firewall keeps the preview but does not generate: %+v", rep)
	}
	rep = deriveReport()
	setGeneration(&rep, &edkstore.Firewall{Name: "palo-alto", PolicyGeneration: true}, nil, time.Now())
	if rep.Generation != policy.GenerationEnabled || len(rep.Reasons) != 0 {
		t.Fatalf("%+v", rep)
	}
	stale := policy.Report{SourceHealth: policy.SourceUnavailable}
	setGeneration(&stale, &edkstore.Firewall{PolicyGeneration: true}, nil, time.Now())
	if stale.Generation != "" {
		t.Fatalf("a report with no translation has no generation state: %+v", stale)
	}
}

func TestRejectedDeriveWaitsUnlessItChanges(t *testing.T) {
	now := time.Date(2026, 11, 1, 14, 0, 0, 0, time.UTC)
	fw := &edkstore.Firewall{Name: "palo-alto", PolicyGeneration: true}
	failed := deriveReport()
	failed.Generation = policy.GenerationEnabled
	reject(&failed, errors.New(`admission webhook: failed validate: jspath:".network-instance{.name==\"pan-inside-vrf\"}.protocols.bgp-evpn.bgp-instance{.id==1}" error_str:"cannot update object that does not exist" cr_name:"x"`), now)
	if failed.Generation != policy.GenerationRejected ||
		failed.Reasons[0] != `DERIVE_REJECTED: .network-instance{.name=="pan-inside-vrf"}.protocols.bgp-evpn.bgp-instance{.id==1}: cannot update object that does not exist` {
		t.Fatalf("%q", failed.Reasons)
	}
	stored := storedReport(t, failed)

	same := deriveReport()
	setGeneration(&same, fw, stored, now.Add(5*time.Minute))
	if same.Generation != policy.GenerationRejected || len(same.Reasons) != 1 {
		t.Fatalf("same translation is held: %+v", same)
	}
	later := deriveReport()
	setGeneration(&later, fw, stored, now.Add(RejectedRetry))
	if later.Generation != policy.GenerationEnabled {
		t.Fatalf("retried after the hold-off: %+v", later)
	}
	changed := deriveReport()
	changed.Derived.Hash = "h2"
	setGeneration(&changed, fw, stored, now.Add(time.Minute))
	if changed.Generation != policy.GenerationEnabled {
		t.Fatalf("a new translation is tried at once: %+v", changed)
	}
}

func TestSimpleRouterBlocksGeneration(t *testing.T) {
	rep := deriveReport()
	rep.Derived.Blockers = []string{"ROUTER_NOT_EVPN: pan-inside/pan-inside-vrf is Simple"}
	setGeneration(&rep, &edkstore.Firewall{Name: "palo-alto", PolicyGeneration: true}, nil, time.Now())
	if rep.Generation != policy.GenerationBlocked || len(rep.Reasons) != 1 {
		t.Fatalf("%+v", rep)
	}
}

func TestUncommittedReportIsRejectedOnTheNextPoll(t *testing.T) {
	now := time.Date(2026, 11, 1, 14, 0, 0, 0, time.UTC)
	attempts = map[string]attempt{}
	first := deriveReport()
	first.Generation = policy.GenerationEnabled
	checkCommitted(&first, policy.GenerationDisabled, "", "ns/palo-alto", now)
	if first.Generation != policy.GenerationEnabled {
		t.Fatalf("first write is attempted: %+v", first)
	}
	slow := deriveReport()
	slow.Generation = policy.GenerationEnabled
	checkCommitted(&slow, policy.GenerationDisabled, "", "ns/palo-alto", now.Add(CommitWait))
	if slow.Generation != policy.GenerationEnabled {
		t.Fatalf("one slow commit is not a refusal: %+v", slow)
	}
	next := deriveReport()
	next.Generation = policy.GenerationEnabled
	checkCommitted(&next, policy.GenerationDisabled, "", "ns/palo-alto", now.Add(2*CommitWait))
	if next.Generation != policy.GenerationRejected || next.Reasons[0] != "DERIVE_REJECTED: "+errNotCommitted.Error() {
		t.Fatalf("status never moved: %+v", next)
	}

	attempts = map[string]attempt{}
	late := deriveReport()
	late.Generation = policy.GenerationEnabled
	checkCommitted(&late, policy.GenerationDisabled, "", "ns/palo-alto", now)
	checkCommitted(&late, policy.GenerationDisabled, "", "ns/palo-alto", now.Add(CommitWait))
	checkCommitted(&late, policy.GenerationEnabled, "h1", "ns/palo-alto", now.Add(2*CommitWait))
	if late.Generation != policy.GenerationEnabled || len(attempts) != 0 {
		t.Fatalf("a commit seen on the second poll stays Enabled: %+v %v", late, attempts)
	}

	attempts = map[string]attempt{}
	ok := deriveReport()
	ok.Generation = policy.GenerationEnabled
	checkCommitted(&ok, policy.GenerationDisabled, "", "ns/palo-alto", now)
	again := deriveReport()
	again.Generation = policy.GenerationEnabled
	checkCommitted(&again, policy.GenerationEnabled, "h1", "ns/palo-alto", now.Add(time.Minute))
	if again.Generation != policy.GenerationEnabled || len(attempts) != 0 {
		t.Fatalf("committed translation stays Enabled: %+v %v", again, attempts)
	}
}

func TestOnlyAnEnabledReportClaimsItsGroupTags(t *testing.T) {
	claimed := map[string]string{"eda-red": "a-first"}
	rep := deriveReport()
	rep.Firewall = "palo-alto"
	rep.Derived.GroupTags = []policy.DerivedGroupTag{{Name: "eda-red"}, {Name: "eda-blue"}}
	rep.Generation = policy.GenerationDisabled
	claimTags(claimed, &rep)
	if len(claimed) != 1 {
		t.Fatalf("a preview claims nothing: %v", claimed)
	}
	rep.Generation = policy.GenerationEnabled
	claimTags(claimed, &rep)
	if claimed["eda-red"] != "a-first" || claimed["eda-blue"] != "palo-alto" {
		t.Fatalf("the first claim stands: %v", claimed)
	}
}

func TestCarriedReasonsDropGenerationState(t *testing.T) {
	last := policy.Report{SourceHealth: policy.SourceOK, Reasons: []string{"MICROSEGMENTATION_APP_UNAVAILABLE", "DERIVE_REJECTED: x", "POLICY_GENERATION_DISABLED: firewall f"},
		Derived: &policy.Derived{Hash: "h1"}, VirtualNetworks: []string{"pan-inside"}}
	next := policy.Report{SourceHealth: policy.SourceUnavailable}
	carryLastGood(&next, storedReport(t, last))
	if len(next.Reasons) != 1 || next.Reasons[0] != "MICROSEGMENTATION_APP_UNAVAILABLE" {
		t.Fatalf("%q", next.Reasons)
	}
	if next.Derived == nil || next.Derived.Hash != "h1" || len(next.VirtualNetworks) != 1 {
		t.Fatalf("an unreadable firewall never removes the policy: %+v", next)
	}
}

func TestFortinetFirewallIsDefinedButHasNoReaderYet(t *testing.T) {
	fw := &edkstore.Firewall{Name: "fortigate", Vendor: "fortinet"}
	rep := evaluateFirewall(context.Background(), nil, "ns", fw, nil)
	if rep.SourceHealth != policy.SourceUnavailable || rep.Vendor != "fortinet" || rep.Firewall != "fortigate" ||
		rep.ManagementScope != "root" || rep.ExportMarker != policy.MarkerSectionLabel ||
		rep.ManagementMode != "fortios-rest-api-direct" || len(rep.Reasons) != 1 {
		t.Fatalf("%+v", rep)
	}
}

func TestOnlyFirewallsWithPolicyReportEnabledAreReported(t *testing.T) {
	got := reporting([]edkstore.Firewall{
		{Name: "palo-alto", PolicyReport: true, PolicyGeneration: true},
		{Name: "fortigate"},
		{Name: "fortigate-2", PolicyGeneration: true},
	})
	if len(got) != 1 || got[0].Name != "palo-alto" {
		t.Fatalf("%+v", got)
	}
}

func TestUnchangedPolicyReportIsNotRewritten(t *testing.T) {
	a := policy.Report{Firewall: "palo-alto", SourceHealth: policy.SourceOK, CapturedAt: "2026-11-01T12:00:00Z"}
	b := a
	b.CapturedAt = "2026-11-01T12:01:00Z"
	if edkstore.PolicyReportChanged(storedReport(t, a), storedReport(t, b)) {
		t.Fatal("only capturedAt differs")
	}
	b.SourceHealth = policy.SourceStale
	if !edkstore.PolicyReportChanged(storedReport(t, a), storedReport(t, b)) {
		t.Fatal("health changed")
	}
}
