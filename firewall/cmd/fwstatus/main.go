package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"sort"
	"strings"
	"time"

	"eda.dev/edk/pkg/utils/logger"

	"github.com/eda-labs/firewall/internal/edkstore"
	"github.com/eda-labs/firewall/internal/probe"
	"github.com/eda-labs/firewall/internal/status"
)

func main() {
	namespace := flag.String("namespace", "", "EDA namespace (default: current kubeconfig namespace)")
	once := flag.Bool("once", false, "poll once and exit")
	pollOnly := flag.Bool("poll-only", false, "read health, BGP, and events; do not push NIC config")
	allNS := flag.Bool("all-namespaces", false, "poll every namespace")
	interval := flag.Duration("interval", time.Minute, "poll interval")
	flag.Parse()

	log := logger.GetEdkLogger().WithName("fwstatus")
	ns := *namespace
	if *allNS {
		ns = ""
	} else if ns == "" {
		var err error
		ns, err = edkstore.CurrentNamespace()
		if err != nil || ns == "" {
			log.Fatal(err, "namespace is required; pass -namespace")
		}
	}
	store, err := edkstore.New()
	if err != nil {
		log.Fatal(err, "EDA SDK client")
	}

	ctx := context.Background()
	for {
		if err := syncOnce(ctx, log, store, ns, *pollOnly); err != nil {
			log.Error(err, "poll failed", "namespace", ns)
		}
		if *once {
			return
		}
		time.Sleep(*interval)
	}
}

func syncOnce(ctx context.Context, log logger.Logger, store *edkstore.Store, namespace string, pollOnly bool) error {
	firewalls, err := store.ListFirewalls(ctx, namespace)
	if err != nil {
		return err
	}
	ifaces, err := store.ListInterfaces(ctx, namespace)
	if err != nil {
		return err
	}
	checked := time.Now().UTC().Format(time.RFC3339)
	log.Info("polling firewalls", "namespace", namespace, "count", len(firewalls), "interfaces", len(ifaces))
	for _, fw := range firewalls {
		ns := fw.Namespace
		if ns == "" {
			ns = namespace
		}
		user, pass, err := store.Secret(ctx, ns, fw.Secret)
		if err != nil {
			log.Warn("credential secret", "firewall", fw.Name, "secret", fw.Secret, "err", err.Error())
			user, pass = "", ""
		}
		enqueued := ""
		target := probe.Target{
			Vendor: fw.Vendor, URL: fw.URL, Username: user, Password: pass, Insecure: fw.Insecure,
			OnCommit: func(job string) { enqueued = job },
		}
		applied := status.ApplyInput{Vendor: fw.Vendor}
		noteApply := func(err error) {
			switch {
			case err == nil:
			case errors.Is(err, probe.ErrCommitQueued):
				applied.Queued = true
			case applied.ApplyErr == "":
				applied.ApplyErr = shorten(err.Error())
			}
		}
		nics := edkstore.NicsFor(ifaces, ns, fw.Name)
		for i := range nics {
			if len(nics[i].Services) > 0 {
				store.ResolveServices(ctx, ns, &nics[i])
			}
		}
		live, deleting := splitNICs(nics)
		var defaults map[string]probe.DefaultResult
		if pollOnly {
			defaults = probe.Defaults(ctx, target, defaultNICs(live), sessionNICs(live), false)
		}
		if !pollOnly {
			pushedRaw, annErr := store.Annotation(ctx, ns, fw.Name, edkstore.PushedAnnotation)
			remembered, badJSON := loadPushed(pushedRaw)
			if annErr != nil {
				log.Warn("read pushed config", "firewall", fw.Name, "err", annErr.Error())
			}
			if badJSON {
				log.Warn("pushed config annotation is not JSON", "firewall", fw.Name)
			}
			pending := pendingWithdraw(remembered, live, deleting)
			withdrawErr := probe.Withdraw(ctx, target, pending)
			noteApply(withdrawErr)
			if withdrawErr != nil {
				log.Warn("firewall API withdraw", "firewall", fw.Name, "vendor", fw.Vendor, "err", withdrawErr.Error())
			} else {
				for _, nic := range deleting {
					if nic.CRName == "" {
						continue
					}
					if err := store.RemoveFinalizer(ctx, ns, nic.CRName, edkstore.VendorFinalizer); err != nil {
						log.Warn("remove finalizer", "interface", nic.CRName, "err", err.Error())
					}
				}
			}
			for _, nic := range live {
				if !vendorConfig(nic) || nic.CRName == "" {
					continue
				}
				if err := store.EnsureFinalizer(ctx, ns, nic.CRName, edkstore.VendorFinalizer); err != nil {
					log.Warn("add finalizer", "interface", nic.CRName, "err", err.Error())
				}
			}
			if err := probe.Apply(ctx, target, configuredNICs(live)); err != nil {
				noteApply(err)
				log.Warn("firewall API apply", "firewall", fw.Name, "vendor", fw.Vendor, "err", err.Error())
			}
			if err := probe.ApplySessions(ctx, target, configuredSessions(live)); err != nil {
				noteApply(err)
				log.Warn("firewall BGP apply", "firewall", fw.Name, "vendor", fw.Vendor, "err", err.Error())
			}
			if err := probe.ApplyServices(ctx, target, configuredServices(live)); err != nil {
				noteApply(err)
				log.Warn("firewall services apply", "firewall", fw.Name, "vendor", fw.Vendor, "err", err.Error())
			}
			defaults = probe.Defaults(ctx, target, defaultNICs(live), sessionNICs(live), true)
			if enqueued != "" {
				if err := store.SetAnnotation(ctx, ns, fw.Name, edkstore.CommitAnnotation, enqueued); err != nil {
					log.Warn("write commit job", "firewall", fw.Name, "err", err.Error())
				}
			}
			if annErr == nil && !badJSON {
				next := carryUnresolved(managedNow(live), remembered, live)
				if withdrawErr != nil {
					next = append(next, pending...)
				}
				raw := ""
				if len(next) > 0 {
					encoded, err := json.Marshal(next)
					if err != nil {
						log.Warn("encode pushed config", "firewall", fw.Name, "err", err.Error())
					} else {
						raw = string(encoded)
					}
				}
				if err := store.SetAnnotation(ctx, ns, fw.Name, edkstore.PushedAnnotation, raw); err != nil {
					log.Warn("write pushed config", "firewall", fw.Name, "err", err.Error())
				}
			}
		}
		result, err := probe.Poll(ctx, target)
		if err != nil {
			log.Warn("probe", "firewall", fw.Name, "err", err.Error())
			result = probe.Result{Message: err.Error()}
		}
		polled := toProbe(result)
		fwStatus, perNIC := status.Build(fw.Vendor, checked, live, polled)
		now := time.Now()
		markApplied(perNIC, live, polled, applied, now)
		if fw.Vendor == "paloalto" && anyState(perNIC, status.ConfigPending) {
			job := enqueued
			if job == "" {
				job, _ = store.Annotation(ctx, ns, fw.Name, edkstore.CommitAnnotation)
			}
			if job != "" {
				if c, err := probe.PaloAltoJob(ctx, target, job); err == nil {
					applied.Commit = status.Commit{ID: c.ID, Status: c.Status, Result: c.Result, Detail: c.Detail}
					markApplied(perNIC, live, polled, applied, now)
				}
			}
		}
		markDefaults(perNIC, defaults)
		if err := store.WriteFirewallStatus(ctx, ns, fw.Name, fwStatus); err != nil {
			log.Error(err, "write firewall status", "firewall", fw.Name)
			continue
		}
		for name, nicStatus := range perNIC {
			if err := store.WriteInterfaceStatus(ctx, ns, name, nicStatus); err != nil {
				log.Error(err, "write interface status", "interface", name)
			}
		}
		if err := store.UpsertReport(ctx, ns, fw.Name, reportSpec(fw.Name, fwStatus, perNIC)); err != nil {
			log.Error(err, "write firewall report", "firewall", fw.Name)
		}
		if result.APIOk {
			inventory := map[string][]string{"port": result.Ports, "tenant": result.Tenants}
			if err := store.SyncInventory(ctx, ns, fw.Name, inventory); err != nil {
				log.Warn("write firewall inventory", "firewall", fw.Name, "err", err.Error())
			}
		}
		log.Info("firewall", "name", fw.Name, "state", fwStatus.OperationalState, "health", fwStatus.Health)
	}
	syncPolicies(ctx, log, store, namespace, firewalls, checked)
	return nil
}

func configuredNICs(nics []status.InterfaceSpec) []probe.Desired {
	out := make([]probe.Desired, 0)
	for _, nic := range nics {
		if !nic.ConfigureFirewall {
			continue
		}
		out = append(out, probe.Desired{
			Name: nic.Name, Address: nic.Address, Zone: nic.Zone, Vlan: nic.Vlan,
			AllowPing: nic.AllowPing, Enabled: nic.Enabled, Tenant: nic.Tenant,
		})
	}
	return out
}

// configuredSessions is the eBGP to write. Configure Firewall off is observe
// only, so those NICs get no session.
func configuredSessions(nics []status.InterfaceSpec) []probe.SessionConfig {
	out := make([]probe.SessionConfig, 0)
	for _, nic := range nics {
		if !nic.ConfigureFirewall || !hasSession(nic) {
			continue
		}
		gateway, host, err := fabricPeer(nic)
		if err != nil {
			continue
		}
		out = append(out, probe.SessionConfig{
			Mode:        nic.BGPMode,
			LocalAS:     nic.LocalAS,
			PeerAS:      nic.PeerAS,
			Neighbor:    host,
			Gateway:     gateway,
			Interface:   probe.PushedName(nic.Name, nic.Vlan),
			LocalPrefix: nic.Address,
			Tenant:      nic.Tenant,
			IPv4:        nic.HasFamily("ipv4-unicast"),
			EVPN:        nic.HasFamily("evpn"),
			Advertise:   advertised(nic),
		})
	}
	return out
}

// fabricPeer is the fabric address the firewall peers with, and the firewall
// host. Fabric Peer IP overrides the address derived from the NIC prefix.
func fabricPeer(nic status.InterfaceSpec) (string, string, error) {
	gateway, host, err := probe.Gateway(nic.Address)
	if nic.PeerIP == "" {
		return gateway, host, err
	}
	if host == "" {
		host, _, _ = strings.Cut(nic.Address, "/")
	}
	return nic.PeerIP, host, nil
}

// configuredServices is the VXLAN services to write for Advanced Networking
// NICs. A service its bridge domain could not resolve is left out.
func configuredServices(nics []status.InterfaceSpec) []probe.ServiceConfig {
	out := make([]probe.ServiceConfig, 0)
	for _, nic := range nics {
		if !nic.ConfigureFirewall || !nic.Advanced {
			continue
		}
		source := probe.PushedName(nic.Name, nic.Vlan)
		if nic.VTEP != "" {
			source = probe.VTEPLoopback
		}
		for _, svc := range nic.Services {
			if !svc.Ready() {
				continue
			}
			out = append(out, probe.ServiceConfig{
				CRName:      nic.CRName,
				Tenant:      svc.Tenant,
				Source:      source,
				VTEP:        nic.VTEP,
				VNI:         svc.VNI,
				EVI:         svc.EVI,
				RouteTarget: svc.RouteTarget,
				Address:     svc.Address,
				AllowPing:   svc.AllowPing,
			})
		}
	}
	return out
}

// defaultNICs are the live interfaces with a Default Route mode.
func defaultNICs(nics []status.InterfaceSpec) []probe.DefaultNIC {
	out := make([]probe.DefaultNIC, 0)
	for _, nic := range nics {
		if nic.DefaultMode != probe.DefaultFabricStatic && nic.DefaultMode != probe.DefaultFirewallBGP {
			continue
		}
		if nic.DefaultMode == probe.DefaultFirewallBGP && (!nic.ConfigureFirewall || !hasSession(nic)) {
			continue
		}
		d := asDefaultNIC(nic)
		d.Mode, d.NextHop = nic.DefaultMode, nic.DefaultNextHop
		out = append(out, d)
	}
	return out
}

// sessionNICs are the live interfaces whose BGP session the collector writes.
func sessionNICs(nics []status.InterfaceSpec) []probe.DefaultNIC {
	out := make([]probe.DefaultNIC, 0)
	for _, nic := range nics {
		if nic.ConfigureFirewall && hasSession(nic) {
			out = append(out, asDefaultNIC(nic))
		}
	}
	return out
}

func asDefaultNIC(nic status.InterfaceSpec) probe.DefaultNIC {
	gateway, _, _ := fabricPeer(nic)
	return probe.DefaultNIC{
		CRName: nic.CRName, Tenant: nic.Tenant, Interface: probe.PushedName(nic.Name, nic.Vlan),
		LocalPrefix: nic.Address, Gateway: gateway, LocalAS: nic.LocalAS,
	}
}

// markDefaults puts each Default Route outcome on its interface status.
func markDefaults(perNIC map[string]status.InterfaceStatus, defaults map[string]probe.DefaultResult) {
	for name, result := range defaults {
		st, ok := perNIC[name]
		if !ok {
			continue
		}
		st.DefaultRoute, st.DefaultRouteDetail = result.State, shorten(result.Detail)
		perNIC[name] = st
	}
}

func hasSession(nic status.InterfaceSpec) bool {
	return nic.BGPMode == "ebgp" && nic.LocalAS >= 1 && nic.PeerAS >= 1 && nic.Address != "" && nic.Name != ""
}

// advertised is the prefix an Advanced Networking NIC originates so the
// leaves can reach the FortiGate VXLAN source: the VTEP /32 when set,
// otherwise the NIC subnet.
func advertised(nic status.InterfaceSpec) string {
	if !nic.Advanced || !nic.HasFamily("ipv4-unicast") {
		return ""
	}
	if nic.VTEP != "" {
		return probe.NetworkOf(nic.VTEP)
	}
	return probe.NetworkOf(nic.Address)
}

func reportSpec(firewall string, st status.FirewallStatus, perNIC map[string]status.InterfaceStatus) map[string]any {
	raw, err := json.Marshal(st)
	if err != nil {
		return map[string]any{"firewall": firewall}
	}
	spec := map[string]any{}
	if err := json.Unmarshal(raw, &spec); err != nil {
		return map[string]any{"firewall": firewall}
	}
	spec["firewall"] = firewall
	if len(st.Ports) > 0 {
		ports := make([]any, 0, len(st.Ports))
		for _, port := range st.Ports {
			ports = append(ports, port)
		}
		spec["ports"] = ports
	}
	names := make([]string, 0, len(perNIC))
	for name := range perNIC {
		names = append(names, name)
	}
	sort.Strings(names)
	ifaces := make([]any, 0, len(perNIC))
	for _, name := range names {
		nic := perNIC[name]
		row := map[string]any{
			"name":             name,
			"operationalState": nic.OperationalState,
			"observedAddress":  nic.ObservedAddress,
			"zone":             nic.Zone,
			"attachmentName":   nic.AttachmentName,
			"virtualNetwork":   nic.VirtualNetwork,
			"message":          nic.Message,
		}
		for key, value := range map[string]string{
			"configState": nic.ConfigState, "configDetail": nic.ConfigDetail, "commitJob": nic.CommitJob,
			"appliedAt": nic.AppliedAt, "pendingSince": nic.PendingSince,
		} {
			if value != "" {
				row[key] = value
			}
		}
		if nic.ObservedGeneration > 0 {
			row["observedGeneration"] = nic.ObservedGeneration
		}
		if len(nic.Services) > 0 {
			services := make([]any, 0, len(nic.Services))
			for _, svc := range nic.Services {
				services = append(services, map[string]any{
					"virtualNetwork": svc.VirtualNetwork,
					"bridgeDomain":   svc.BridgeDomain,
					"vni":            svc.VNI,
					"evi":            svc.EVI,
					"routeTarget":    svc.RouteTarget,
					"interface":      svc.Interface,
					"message":        svc.Message,
				})
			}
			row["services"] = services
		}
		ifaces = append(ifaces, row)
	}
	spec["interfaces"] = ifaces
	return spec
}

// markApplied sets the config state of each live NIC from the read-back.
func markApplied(perNIC map[string]status.InterfaceStatus, live []status.InterfaceSpec, polled status.Probe, in status.ApplyInput, now time.Time) {
	for _, nic := range live {
		st, ok := perNIC[nic.CRName]
		if !ok {
			continue
		}
		st.ConfigState, st.ConfigDetail = status.ConfigState(nic, polled, in)
		st.CommitJob = ""
		if st.ConfigState != status.ConfigNotManaged {
			st.CommitJob = in.Commit.ID
		}
		st.AppliedAt, st.PendingSince = "", ""
		status.Stamp(&st, nic.Track, now)
		perNIC[nic.CRName] = st
	}
}

func anyState(perNIC map[string]status.InterfaceStatus, state string) bool {
	for _, st := range perNIC {
		if st.ConfigState == state {
			return true
		}
	}
	return false
}

// shorten keeps an apply error readable in status.
func shorten(msg string) string {
	msg = strings.Join(strings.Fields(msg), " ")
	if len(msg) > 240 {
		return msg[:240] + "..."
	}
	return msg
}

func toProbe(result probe.Result) status.Probe {
	out := status.Probe{
		Reachable: result.Reachable,
		Attempted: result.Attempted,
		APIOk:     result.APIOk,
		Version:   result.Version,
		Serial:    result.Serial,
		Model:     result.Model,
		License:   result.License,
		Message:   result.Message,
		Tenants:   result.Tenants,
		Ports:     result.Ports,
	}
	for _, iface := range result.Ifaces {
		out.Ifaces = append(out.Ifaces, status.Observation{
			Name: iface.Name, Address: iface.Address, Oper: iface.Oper, Zone: iface.Zone,
		})
	}
	for _, session := range result.BGP {
		out.BGP = append(out.BGP, status.Session{
			Neighbor: session.Neighbor, State: session.State, Mode: session.Mode,
		})
	}
	for _, event := range result.Events {
		out.Events = append(out.Events, status.Event{
			Time: event.Time, Severity: event.Severity, Message: event.Message,
		})
	}
	return out
}
