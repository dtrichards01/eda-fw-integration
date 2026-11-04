package status

import (
	"strings"
	"testing"
	"time"
)

func appliedNIC() InterfaceSpec {
	return InterfaceSpec{
		CRName: "pan-inside", Name: "ethernet1/1", Address: "10.31.11.2/30", Zone: "inside",
		Enabled: true, ConfigureFirewall: true, BGPMode: "ebgp", LocalAS: 65001, PeerAS: 65100,
	}
}

func runningProbe(state string) Probe {
	return Probe{
		Reachable: true, Attempted: true, APIOk: true,
		Ifaces: []Observation{{Name: "ethernet1/1", Address: "10.31.11.2/30", Oper: "up", Zone: "inside"}},
		BGP:    []Session{{Neighbor: "10.31.11.1", State: state}},
	}
}

func TestRunningConfigWithSessionUpIsVerified(t *testing.T) {
	state, detail := ConfigState(appliedNIC(), runningProbe("Established"), ApplyInput{Vendor: "paloalto"})
	if state != ConfigVerified || detail != "" {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestPaloAltoHwEntryBeforeTheLogicalInterfaceIsIgnored(t *testing.T) {
	probe := runningProbe("Established")
	probe.Ifaces = append([]Observation{{Name: "ethernet1/1", Oper: "up"}}, probe.Ifaces...)
	state, detail := ConfigState(appliedNIC(), probe, ApplyInput{Vendor: "paloalto"})
	if state != ConfigVerified {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestVlanNICIsReadOnItsSubinterface(t *testing.T) {
	nic := appliedNIC()
	nic.Vlan = 21
	probe := runningProbe("Established")
	probe.Ifaces[0].Address, probe.Ifaces[0].Zone = "", ""
	probe.Ifaces = append(probe.Ifaces, Observation{Name: "ethernet1/1.21", Address: "10.31.11.2/30", Zone: "inside"})
	if state, detail := ConfigState(nic, probe, ApplyInput{Vendor: "paloalto"}); state != ConfigVerified {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestRunningConfigWithSessionDownIsAppliedNotVerified(t *testing.T) {
	state, _ := ConfigState(appliedNIC(), runningProbe("Active"), ApplyInput{Vendor: "paloalto"})
	if state != ConfigApplied {
		t.Fatalf("got %s", state)
	}
}

func TestQueuedCommitIsCommittingAndSaysWhatIsMissing(t *testing.T) {
	probe := runningProbe("Established")
	probe.Ifaces[0].Address = ""
	probe.BGP = nil
	state, detail := ConfigState(appliedNIC(), probe, ApplyInput{
		Vendor: "paloalto", Commit: Commit{ID: "4300", Status: "ACT"},
	})
	if state != ConfigCommitting || !strings.Contains(detail, "commit job 4300 ACT") ||
		!strings.Contains(detail, "address 10.31.11.2/30") || !strings.Contains(detail, "BGP peer") {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestFailedCommitIsFailedWithTheJobDetail(t *testing.T) {
	probe := runningProbe("Established")
	probe.Ifaces[0].Zone = "outside"
	state, detail := ConfigState(appliedNIC(), probe, ApplyInput{
		Vendor: "paloalto", Commit: Commit{ID: "4301", Status: "FIN", Result: "FAIL", Detail: "zone inside is invalid"},
	})
	if state != ConfigFailed || !strings.Contains(detail, "4301 failed: zone inside is invalid") {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestFinishedCommitWithoutTheChangeStaysPending(t *testing.T) {
	probe := runningProbe("Established")
	probe.Ifaces[0].Address = "10.31.12.2/30"
	state, detail := ConfigState(appliedNIC(), probe, ApplyInput{
		Vendor: "paloalto", Commit: Commit{ID: "4302", Status: "FIN", Result: "OK"},
	})
	if state != ConfigPending || !strings.Contains(detail, "commit job 4302 finished") {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestApplyErrorIsFailed(t *testing.T) {
	probe := runningProbe("Established")
	probe.BGP = nil
	state, detail := ConfigState(appliedNIC(), probe, ApplyInput{Vendor: "fortinet", ApplyErr: "HTTP 500"})
	if state != ConfigFailed || detail != "apply: HTTP 500" {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestFortiGateWithoutZoneInThePollIsApplied(t *testing.T) {
	probe := runningProbe("Established")
	probe.Ifaces[0].Zone = ""
	state, _ := ConfigState(appliedNIC(), probe, ApplyInput{Vendor: "fortinet"})
	if state != ConfigVerified {
		t.Fatalf("got %s", state)
	}
}

func TestPaloAltoWithoutZoneIsPending(t *testing.T) {
	probe := runningProbe("Established")
	probe.Ifaces[0].Zone = ""
	state, detail := ConfigState(appliedNIC(), probe, ApplyInput{Vendor: "paloalto"})
	if state != ConfigPending || !strings.Contains(detail, "zone inside") {
		t.Fatalf("got %s %q", state, detail)
	}
}

func TestObserveOnlyIsNotManaged(t *testing.T) {
	nic := appliedNIC()
	nic.ConfigureFirewall = false
	if state, _ := ConfigState(nic, Probe{}, ApplyInput{}); state != ConfigNotManaged {
		t.Fatalf("got %s", state)
	}
}

func TestUnreadableAPIIsPendingNotApplied(t *testing.T) {
	state, _ := ConfigState(appliedNIC(), Probe{Reachable: true, Attempted: true}, ApplyInput{Vendor: "paloalto"})
	if state != ConfigPending {
		t.Fatalf("got %s", state)
	}
}

func TestStampKeepsPendingSinceAndFlagsAStuckChange(t *testing.T) {
	now := time.Date(2026, 11, 1, 12, 0, 0, 0, time.UTC)
	st := InterfaceStatus{ConfigState: ConfigPending, ConfigDetail: "not running on the firewall: BGP peer"}
	Stamp(&st, Track{Generation: 3, PrevGeneration: 3, PrevSince: "2026-11-01T11:48:00Z"}, now)
	if st.PendingSince != "2026-11-01T11:48:00Z" || st.ObservedGeneration != 3 ||
		!strings.HasSuffix(st.ConfigDetail, "(not applied within 10m)") {
		t.Fatalf("got %+v", st)
	}
}

func TestStampRestartsTheClockOnANewGeneration(t *testing.T) {
	now := time.Date(2026, 11, 1, 12, 0, 0, 0, time.UTC)
	st := InterfaceStatus{ConfigState: ConfigCommitting}
	Stamp(&st, Track{Generation: 4, PrevGeneration: 3, PrevSince: "2026-11-01T11:00:00Z"}, now)
	if st.PendingSince != "2026-11-01T12:00:00Z" || strings.Contains(st.ConfigDetail, "not applied") {
		t.Fatalf("got %+v", st)
	}
}

func TestStampKeepsAppliedAtWhileTheGenerationHolds(t *testing.T) {
	now := time.Date(2026, 11, 1, 12, 0, 0, 0, time.UTC)
	st := InterfaceStatus{ConfigState: ConfigVerified}
	Stamp(&st, Track{Generation: 3, PrevGeneration: 3, PrevState: ConfigApplied, PrevAppliedAt: "2026-11-01T11:30:00Z"}, now)
	if st.AppliedAt != "2026-11-01T11:30:00Z" || st.PendingSince != "" {
		t.Fatalf("got %+v", st)
	}
}
