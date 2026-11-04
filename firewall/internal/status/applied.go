package status

import (
	"net"
	"strconv"
	"strings"
	"time"
)

// Config states of a FirewallInterface. EDA marks the transaction done when
// the fabric side is rendered. These say whether the firewall has the change.
const (
	ConfigNotManaged = "NotManaged"
	ConfigPending    = "Pending"
	ConfigCommitting = "Committing"
	ConfigApplied    = "Applied"
	ConfigVerified   = "Verified"
	ConfigFailed     = "Failed"
	ConfigRemoving   = "Removing"
)

// StuckAfter is how long a change may stay Pending or Committing before the
// status says so.
const StuckAfter = 10 * time.Minute

// Commit is the last Palo Alto commit the collector enqueued for a firewall.
type Commit struct {
	ID     string
	Status string
	Result string
	Detail string
}

// ApplyInput is what this poll's push did on one firewall.
type ApplyInput struct {
	Vendor   string
	ApplyErr string
	Queued   bool
	Commit   Commit
}

// ConfigState compares the running state the poll read back with the spec.
// Address, zone, the BGP peer and VXLAN services are read back. The ping
// profile is not visible in the poll and is not part of the check.
func ConfigState(nic InterfaceSpec, probe Probe, in ApplyInput) (string, string) {
	if nic.Deleting {
		return ConfigRemoving, ""
	}
	if !nic.ConfigureFirewall {
		return ConfigNotManaged, ""
	}
	if !probe.APIOk {
		return ConfigPending, "firewall API not readable, so the change cannot be checked"
	}
	missing := readBack(in.Vendor, nic, probe)
	if len(missing) == 0 {
		obs, seen := observation(probe, nic.Name)
		if oper, _ := nicState(probe, nic, obs, seen); oper == "Up" {
			return ConfigVerified, ""
		}
		return ConfigApplied, ""
	}
	gap := "not running on the firewall: " + strings.Join(missing, ", ")
	switch {
	case in.Commit.Result == "FAIL":
		return ConfigFailed, "commit job " + in.Commit.ID + " failed: " + in.Commit.Detail
	case in.Queued || in.Commit.Status == "PEND" || in.Commit.Status == "ACT":
		job := "a commit is queued"
		if in.Commit.ID != "" && in.Commit.Status != "FIN" {
			job = "commit job " + in.Commit.ID + " " + in.Commit.Status
		}
		return ConfigCommitting, job + "; " + gap
	case in.ApplyErr != "":
		return ConfigFailed, "apply: " + in.ApplyErr
	case in.Commit.Status == "FIN":
		return ConfigPending, "commit job " + in.Commit.ID + " finished; " + gap
	}
	return ConfigPending, gap
}

// observation is the last entry with the name, as Build reads it. Palo Alto
// lists a port as a hw entry without an address and again as its logical
// interface.
func observation(probe Probe, name string) (Observation, bool) {
	var out Observation
	seen := false
	for _, obs := range probe.Ifaces {
		if obs.Name == name {
			out, seen = obs, true
		}
	}
	return out, seen
}

func readBack(vendor string, nic InterfaceSpec, probe Probe) []string {
	var missing []string
	obs, seen := observation(probe, nic.Name)
	if nic.Vlan > 0 {
		sub := nic.Name + "." + strconv.Itoa(nic.Vlan)
		if strings.HasSuffix(nic.Name, "."+strconv.Itoa(nic.Vlan)) {
			sub = nic.Name
		}
		obs, seen = observation(probe, sub)
	}
	if nic.Address != "" && (!seen || obs.Address == "" || !addressMatch(nic.Address, obs.Address)) {
		missing = append(missing, "address "+nic.Address)
	}
	if nic.Zone != "" && (vendor == "paloalto" || obs.Zone != "") && obs.Zone != nic.Zone {
		missing = append(missing, "zone "+nic.Zone)
	}
	if nic.BGPMode == "ebgp" && nic.LocalAS > 0 && nic.PeerAS > 0 && !sessionConfigured(nic, probe.BGP) {
		missing = append(missing, "BGP peer")
	}
	byName := map[string]bool{}
	for _, o := range probe.Ifaces {
		byName[o.Name] = true
	}
	for _, svc := range nic.Services {
		if svc.Ready() && !byName[ServiceInterface(svc.VNI)] {
			missing = append(missing, ServiceInterface(svc.VNI))
		}
	}
	return missing
}

// sessionConfigured is true when the firewall reports any session to a
// neighbor in the NIC subnet, whatever its state.
func sessionConfigured(nic InterfaceSpec, sessions []Session) bool {
	_, network, err := net.ParseCIDR(nic.Address)
	if err != nil {
		return false
	}
	for _, s := range sessions {
		if network.Contains(hostIP(s.Neighbor)) {
			return true
		}
	}
	return false
}

// Track carries the timestamps of one interface across polls.
type Track struct {
	Generation     int64
	PrevGeneration int64
	PrevState      string
	PrevSince      string
	PrevAppliedAt  string
}

// Stamp sets observedGeneration, pendingSince and appliedAt, and notes a
// change that has not applied within StuckAfter. The note is fixed text: a
// changing note would write the report, an EDA transaction, on every poll.
func Stamp(st *InterfaceStatus, t Track, now time.Time) {
	st.ObservedGeneration = t.Generation
	same := t.Generation == t.PrevGeneration
	stamp := now.UTC().Format(time.RFC3339)
	switch st.ConfigState {
	case ConfigApplied, ConfigVerified:
		st.AppliedAt = stamp
		if same && (t.PrevState == ConfigApplied || t.PrevState == ConfigVerified) && t.PrevAppliedAt != "" {
			st.AppliedAt = t.PrevAppliedAt
		}
	case ConfigPending, ConfigCommitting, ConfigFailed:
		st.PendingSince = stamp
		if same && t.PrevSince != "" {
			st.PendingSince = t.PrevSince
		}
		if since, err := time.Parse(time.RFC3339, st.PendingSince); err == nil && st.ConfigState != ConfigFailed {
			if now.Sub(since) >= StuckAfter {
				st.ConfigDetail = strings.TrimSpace(st.ConfigDetail + " (not applied within 10m)")
			}
		}
	}
}
