package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/netip"
	"sort"
	"strings"
	"time"

	"eda.dev/edk/pkg/utils/logger"

	"github.com/eda-labs/firewall/internal/edkstore"
	"github.com/eda-labs/firewall/internal/policy"
	"github.com/eda-labs/firewall/internal/probe"
	"github.com/eda-labs/firewall/internal/status"
)

// RejectedRetry is how long a derive EDA refused waits before it is tried
// again with the same derived hash. A changed hash is tried on the next poll.
const RejectedRetry = 15 * time.Minute

// CommitWait is how long an Enabled report may take to show up on its own
// status. A report write is accepted by Kubernetes at once and EDA commits it
// afterwards, so a refused transaction is only visible as a status that never
// moves to the new translation.
const CommitWait = 30 * time.Second

// CommitMisses is how many polls after CommitWait must still miss the
// committed status before the report is Rejected. Right after an app install
// the state engine can take longer than one poll.
const CommitMisses = 2

// errNotCommitted is the reason when EDA did not commit an Enabled report.
var errNotCommitted = errors.New("EDA did not commit the derived policy; see the failed FirewallPolicyReport transaction")

type attempt struct {
	hash   string
	at     time.Time
	misses int
}

// attempts are Enabled reports written and not yet seen committed, by namespace/firewall.
var attempts = map[string]attempt{}

// checkCommitted marks an Enabled report Rejected when the previous write of
// the same translation never reached the report status.
func checkCommitted(rep *policy.Report, committedGeneration, committedHash, key string, now time.Time) {
	if rep.Generation != policy.GenerationEnabled {
		delete(attempts, key)
		return
	}
	hash := rep.Derived.Hash
	a, seen := attempts[key]
	switch {
	case committedGeneration == policy.GenerationEnabled && committedHash == hash:
		delete(attempts, key)
	case seen && a.hash == hash && now.Sub(a.at) >= CommitWait:
		a.misses++
		if a.misses < CommitMisses {
			attempts[key] = a
			return
		}
		delete(attempts, key)
		reject(rep, errNotCommitted, now)
	case !seen || a.hash != hash:
		attempts[key] = attempt{hash: hash, at: now}
	}
}

// syncPolicies reads and classifies the security policy of every Firewall
// with Policy Report Enabled into one FirewallPolicyReport named after it.
// It is read-only towards the firewall and the Microsegmentation App. The
// only write is the report; with policy generation enabled on the Firewall,
// that write's transaction also builds the derived GroupTags and
// MicroSegmentationPolicy. A GroupTag two firewalls in a namespace would
// derive is derived by the first by name and used by the other. A report
// whose Firewall is gone or has Policy Report Disabled is deleted with what
// it built.
func syncPolicies(ctx context.Context, log logger.Logger, store *edkstore.Store, namespace string, firewalls []edkstore.Firewall, checked string) {
	now := time.Now().UTC()
	want := map[string]bool{}
	nsOf := func(fw *edkstore.Firewall) string {
		if fw.Namespace == "" {
			return namespace
		}
		return fw.Namespace
	}
	ordered := reporting(firewalls)
	sort.Slice(ordered, func(i, j int) bool {
		return nsOf(&ordered[i])+"/"+ordered[i].Name < nsOf(&ordered[j])+"/"+ordered[j].Name
	})
	claimed := map[string]map[string]string{}
	for i := range ordered {
		fw := &ordered[i]
		ns := nsOf(fw)
		if claimed[ns] == nil {
			claimed[ns] = map[string]string{}
		}
		want[ns+"/"+fw.Name] = true
		previous, err := store.PolicyReport(ctx, ns, fw.Name)
		if err != nil {
			log.Warn("read policy report", "firewall", fw.Name, "err", err.Error())
			continue
		}
		var last map[string]any
		committedGeneration, committedHash := "", ""
		if previous != nil {
			last, committedGeneration, committedHash = previous.Spec, previous.CommittedGeneration, previous.CommittedHash
		}
		rep := evaluateFirewall(ctx, store, ns, fw, claimed[ns])
		rep.CapturedAt = checked
		carryLastGood(&rep, last)
		setGeneration(&rep, fw, last, now)
		checkCommitted(&rep, committedGeneration, committedHash, ns+"/"+fw.Name, now)
		err = store.UpsertPolicyReport(ctx, ns, fw.Name, rep)
		if err != nil && rep.Generation == policy.GenerationEnabled {
			log.Warn("derived policy rejected", "firewall", fw.Name, "err", shorten(err.Error()))
			reject(&rep, err, now)
			err = store.UpsertPolicyReport(ctx, ns, fw.Name, rep)
		}
		if err != nil {
			log.Error(err, "write policy report", "firewall", fw.Name)
			continue
		}
		claimTags(claimed[ns], &rep)
		log.Info("firewall policy", "firewall", fw.Name, "health", rep.SourceHealth, "revision", rep.Snapshot.PolicyRevision,
			"exported", rep.Summary.Exported, "ngfwRequired", rep.Summary.NGFWRequired, "unsupported", rep.Summary.Unsupported,
			"generation", rep.Generation)
	}
	names, err := store.ListPolicyReports(ctx, namespace)
	if err != nil {
		log.Warn("list policy reports", "namespace", namespace, "err", err.Error())
		return
	}
	for _, key := range names {
		if want[key] {
			continue
		}
		ns, name, _ := strings.Cut(key, "/")
		if err := store.DeletePolicyReport(ctx, ns, name); err != nil {
			log.Warn("delete policy report", "report", key, "err", err.Error())
			continue
		}
		log.Info("deleted policy report: firewall gone or Policy Report Disabled", "report", key)
	}
}

// reporting is the firewalls that keep a FirewallPolicyReport.
func reporting(firewalls []edkstore.Firewall) []edkstore.Firewall {
	out := []edkstore.Firewall{}
	for _, fw := range firewalls {
		if fw.PolicyReport {
			out = append(out, fw)
		}
	}
	return out
}

// claimTags records the GroupTags an Enabled report derives, so later
// firewalls in the namespace use them instead of deriving them again.
func claimTags(claimed map[string]string, rep *policy.Report) {
	if rep.Generation != policy.GenerationEnabled || rep.Derived == nil {
		return
	}
	for _, t := range rep.Derived.GroupTags {
		if claimed[t.Name] == "" {
			claimed[t.Name] = rep.Firewall
		}
	}
}

func evaluateFirewall(ctx context.Context, store *edkstore.Store, ns string, fw *edkstore.Firewall, claimed map[string]string) policy.Report {
	cfg := policy.Config{Firewall: fw.Name, Vendor: fw.Vendor, Scope: fw.PolicyScope}
	profile := cfg.Profile()
	cfg.Scope = cfg.ManagementScope()
	unavailable := func(msg string, reasons ...string) policy.Report {
		rep := policy.NewReport(cfg)
		rep.SourceHealth, rep.Message, rep.Reasons = policy.SourceUnavailable, msg, reasons
		return rep
	}
	if profile.ManagementMode == "" {
		return unavailable("vendor "+fw.Vendor+" has no policy profile", "VENDOR_NOT_SUPPORTED: "+fw.Vendor)
	}
	if !profile.Reader {
		return unavailable("the "+fw.Vendor+" policy reader is not in this release; the "+profile.ScopeKind+
			" scope, "+profile.ExportMarker+" marker and "+profile.Identity+" identity are defined",
			"VENDOR_READER_NOT_IMPLEMENTED: "+fw.Vendor)
	}
	user, pass, err := store.Secret(ctx, ns, fw.Secret)
	if err != nil {
		return unavailable("credential secret " + fw.Secret + " unreadable")
	}
	target := probe.Target{Vendor: fw.Vendor, URL: fw.URL, Username: user, Password: pass, Insecure: fw.Insecure}
	read, err := probe.ReadPaloAltoPolicy(ctx, target, cfg.Scope)
	if err != nil {
		return unavailable("policy read: " + err.Error())
	}
	view, err := store.PolicyView(ctx, ns)
	if err != nil {
		return unavailable("read EDA virtual networks: " + err.Error())
	}
	view.ClaimedTags = claimed
	nics, err := store.ListInterfaces(ctx, ns)
	if err != nil {
		return unavailable("read firewall interfaces: " + err.Error())
	}
	view.Hops = hops(edkstore.NicsFor(nics, ns, fw.Name))
	snap := policy.NormalisePAN(cfg.Scope, read.RevisionBefore, read.RevisionAfter, read.Sections, read.Failed)
	return policy.Evaluate(cfg, snap, view)
}

// hops are the enabled interfaces of one firewall with a fabric attachment
// and an address, the next hops steering can use.
func hops(nics []status.InterfaceSpec) []policy.Hop {
	var out []policy.Hop
	for _, nic := range nics {
		if !nic.Enabled || nic.Deleting || nic.Node == "" {
			continue
		}
		prefix, err := netip.ParsePrefix(nic.Address)
		if err != nil || !prefix.Addr().Is4() {
			continue
		}
		out = append(out, policy.Hop{Interface: nic.CRName, Node: nic.Node, Address: prefix.Addr()})
	}
	return out
}

// setGeneration decides whether a report may build its derived policy. The
// Firewall must allow it, and a translation EDA already refused is not
// retried until it changes or RejectedRetry passes.
func setGeneration(rep *policy.Report, fw *edkstore.Firewall, previous map[string]any, now time.Time) {
	rep.Generation, rep.GenerationRejectedAt = "", ""
	if rep.Derived == nil {
		return
	}
	if fw == nil || !fw.PolicyGeneration {
		rep.Generation = policy.GenerationDisabled
		rep.Reasons = append(rep.Reasons, "POLICY_GENERATION_DISABLED: firewall "+rep.Firewall)
		rep.Reasons = append(rep.Reasons, rep.Derived.Blockers...)
		return
	}
	if len(rep.Derived.Blockers) > 0 {
		rep.Generation = policy.GenerationBlocked
		rep.Reasons = append(rep.Reasons, rep.Derived.Blockers...)
		return
	}
	rep.Generation = policy.GenerationEnabled
	last := previousReport(previous)
	if last == nil || last.Generation != policy.GenerationRejected || last.Derived == nil || last.Derived.Hash != rep.Derived.Hash {
		return
	}
	at, err := time.Parse(time.RFC3339, last.GenerationRejectedAt)
	if err != nil || now.Sub(at) >= RejectedRetry {
		return
	}
	rep.Generation, rep.GenerationRejectedAt = policy.GenerationRejected, last.GenerationRejectedAt
	for _, r := range last.Reasons {
		if strings.HasPrefix(r, "DERIVE_REJECTED: ") {
			rep.Reasons = append(rep.Reasons, r)
		}
	}
}

// reject keeps the translation on the report for review but stops the
// config intent from emitting it, and records why EDA refused it.
func reject(rep *policy.Report, err error, now time.Time) {
	rep.Generation = policy.GenerationRejected
	rep.GenerationRejectedAt = now.Format(time.RFC3339)
	rep.Reasons = append(rep.Reasons, "DERIVE_REJECTED: "+rejection(err.Error()))
}

// rejection is the first node validation error of a failed transaction, or
// the start of the message.
func rejection(msg string) string {
	if i := strings.Index(msg, "error_str:"); i >= 0 {
		rest := msg[i+len("error_str:"):]
		detail := strings.Trim(strings.SplitN(rest, " cr_name:", 2)[0], "\" ")
		if j := strings.Index(msg, "jspath:"); j >= 0 && j < i {
			detail = strings.Trim(msg[j+len("jspath:"):i], "\" ") + ": " + detail
		}
		return shorten(strings.ReplaceAll(detail, `\"`, `"`))
	}
	return shorten(msg)
}

func previousReport(previous map[string]any) *policy.Report {
	if previous == nil {
		return nil
	}
	raw, err := json.Marshal(previous)
	if err != nil {
		return nil
	}
	var last policy.Report
	if err := json.Unmarshal(raw, &last); err != nil {
		return nil
	}
	return &last
}

// carryLastGood keeps the last complete evaluation when this read was stale
// or unavailable. Source absence is never proof that a rule was removed.
func carryLastGood(rep *policy.Report, previous map[string]any) {
	if rep.SourceHealth == policy.SourceOK {
		rep.LastSuccessfulRev = rep.Snapshot.PolicyRevision
		return
	}
	last := previousReport(previous)
	if last == nil {
		return
	}
	rep.LastSuccessfulRev = last.LastSuccessfulRev
	rep.Groups, rep.Rules, rep.Summary = last.Groups, last.Rules, last.Summary
	if len(rep.Reasons) == 0 {
		for _, r := range last.Reasons {
			if !strings.HasPrefix(r, "POLICY_GENERATION_DISABLED: ") && !strings.HasPrefix(r, "DERIVE_REJECTED: ") &&
				!strings.HasPrefix(r, "ROUTER_NOT_EVPN: ") {
				rep.Reasons = append(rep.Reasons, r)
			}
		}
	}
	rep.Derived, rep.VirtualNetworks = last.Derived, last.VirtualNetworks
	rep.CorrelationID = last.CorrelationID
	if rep.Snapshot.Problems == nil && rep.Message != "" {
		rep.Snapshot.Problems = []string{rep.Message}
	}
}
