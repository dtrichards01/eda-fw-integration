package edkstore

import "testing"

func TestReportChangedIgnoresLastCheckedAndQuietEvents(t *testing.T) {
	old := map[string]any{"health": float64(100), "lastChecked": "2026-10-29T09:00:00Z"}
	if reportChanged(old, map[string]any{"health": 100, "lastChecked": "2026-10-29T10:00:00Z"}) {
		t.Fatal("only lastChecked differs")
	}
	if !reportChanged(old, map[string]any{"health": 60}) {
		t.Fatal("health change not written")
	}
	info := map[string]any{"time": "02:02:30", "severity": "informational", "message": "Connection to Update server closed"}
	if reportChanged(old, map[string]any{"health": 100, "events": []any{info}}) {
		t.Fatal("informational event written")
	}
	warn := map[string]any{"time": "02:03:00", "severity": "warning", "message": "Interface port3 is down"}
	if !reportChanged(old, map[string]any{"health": 100, "events": []any{warn, info}}) {
		t.Fatal("warning event not written")
	}
}
