// Package edkstore reads and writes firewall resources through the EDA SDK.
// CR status uses the SDK Kubernetes client. The state-db path is published
// only when FWSTATUS_STATE_DB=1, which is the in-cluster state aggregator.
package edkstore

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"

	"eda.dev/edk/pkg/cr"
	"eda.dev/edk/pkg/state"
	edkk8s "eda.dev/edk/pkg/utils/kubernetes"
	"eda.dev/edk/pkg/utils/logger"
	apierrors "k8s.io/apimachinery/pkg/api/errors"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"
	"k8s.io/apimachinery/pkg/runtime/schema"
	"k8s.io/client-go/dynamic"

	"github.com/eda-labs/firewall/internal/status"
)

const (
	group   = "firewall.eda.labs"
	version = "v1alpha1"
	// VendorFinalizer keeps a FirewallInterface until the collector removes
	// the NIC and BGP neighbor from the firewall.
	VendorFinalizer = "firewall.eda.labs/vendor-config"
	// PushedAnnotation is the last NIC set written to that firewall.
	PushedAnnotation = "firewall.eda.labs/vendor-pushed"
	// CommitAnnotation is the last Palo Alto commit job the collector enqueued.
	CommitAnnotation = "firewall.eda.labs/last-commit"
)

var errUnchanged = errors.New("unchanged")

var (
	firewallGVR  = schema.GroupVersionResource{Group: group, Version: version, Resource: "firewalls"}
	ifaceGVR     = schema.GroupVersionResource{Group: group, Version: version, Resource: "firewallinterfaces"}
	secretGVR    = schema.GroupVersionResource{Group: "", Version: "v1", Resource: "secrets"}
	reportGVR    = schema.GroupVersionResource{Group: group, Version: version, Resource: "firewallreports"}
	inventoryGVR = schema.GroupVersionResource{Group: group, Version: version, Resource: "firewallinventories"}
	// Bridge domains built inside a virtual network are visible here with this label.
	bridgeDomainGVR = schema.GroupVersionResource{Group: "services.eda.nokia.com", Version: "v2", Resource: "bridgedomains"}
)

const (
	virtualNetworkLabel = "services.eda.nokia.com/virtualnetwork"
	firewallLabel       = "firewall.eda.labs/firewall"
)

// Store is the EDA API client for this app.
type Store struct {
	dyn dynamic.Interface
	log logger.Logger
}

// New opens an EDA API client with the SDK Kubernetes config
// (in-cluster, otherwise KUBECONFIG or ~/.kube/config).
func New() (*Store, error) {
	dyn, err := edkk8s.NewDynamicClient()
	if err != nil {
		return nil, err
	}
	return &Store{dyn: dyn, log: logger.GetEdkLogger().WithName("fwstatus")}, nil
}

// CurrentNamespace is the namespace of the current SDK kubeconfig context.
func CurrentNamespace() (string, error) {
	return edkk8s.GetCurrentContextNamespace()
}

// StatusPath is the EDA state-db path for a resource status.
func StatusPath(namespace, kind, name string) string {
	return cr.DbCrStatusJsPath(namespace, group, version, kind, name)
}

// Firewall is the spec the collector needs.
type Firewall struct {
	Namespace string
	Name      string
	Vendor    string
	URL       string
	Secret    string
	Insecure  bool
	// PolicyReport is true only for spec.policyReport Enabled.
	PolicyReport bool
	// PolicyGeneration is true only for spec.policyGeneration Enabled.
	PolicyGeneration bool
	// PolicyScope is spec.policyScope, the vsys or VDOM the policy is read
	// from. Empty means the vendor default.
	PolicyScope string
}

// Interface is one FirewallInterface spec.
type Interface struct {
	Namespace string
	Firewall  string
	status.InterfaceSpec
}

// ListFirewalls returns external endpoints in the namespace.
func (s *Store) ListFirewalls(ctx context.Context, namespace string) ([]Firewall, error) {
	list, err := s.list(ctx, firewallGVR, namespace)
	if err != nil {
		return nil, err
	}
	out := make([]Firewall, 0, len(list.Items))
	for _, item := range list.Items {
		insecure, _, _ := unstructured.NestedBool(item.Object, "spec", "management", "insecureSkipVerify")
		url, _, _ := unstructured.NestedString(item.Object, "spec", "management", "url")
		secret, _, _ := unstructured.NestedString(item.Object, "spec", "management", "secretRef")
		vendor, _, _ := unstructured.NestedString(item.Object, "spec", "vendor")
		report, _, _ := unstructured.NestedString(item.Object, "spec", "policyReport")
		generation, _, _ := unstructured.NestedString(item.Object, "spec", "policyGeneration")
		scope, _, _ := unstructured.NestedString(item.Object, "spec", "policyScope")
		out = append(out, Firewall{
			Name: item.GetName(), Vendor: vendor, URL: url, Secret: secret, Insecure: insecure,
			Namespace: item.GetNamespace(), PolicyReport: report == "Enabled",
			PolicyGeneration: generation == "Enabled", PolicyScope: scope,
		})
	}
	return out, nil
}

// ListInterfaces returns NICs in the namespace.
func (s *Store) ListInterfaces(ctx context.Context, namespace string) ([]Interface, error) {
	list, err := s.list(ctx, ifaceGVR, namespace)
	if err != nil {
		return nil, err
	}
	out := make([]Interface, 0, len(list.Items))
	for _, item := range list.Items {
		nic := Interface{
			Namespace:     item.GetNamespace(),
			InterfaceSpec: status.InterfaceSpec{CRName: item.GetName()},
		}
		nic.Firewall, _, _ = unstructured.NestedString(item.Object, "spec", "firewall")
		nic.Name, _, _ = unstructured.NestedString(item.Object, "spec", "name")
		nic.Side, _, _ = unstructured.NestedString(item.Object, "spec", "side")
		nic.Address, _, _ = unstructured.NestedString(item.Object, "spec", "address")
		nic.Vlan = nestedInt(item.Object, "spec", "vlanID")
		nic.Zone, _, _ = unstructured.NestedString(item.Object, "spec", "zone")
		nic.Tenant, _, _ = unstructured.NestedString(item.Object, "spec", "tenant")
		nic.AllowPing, _, _ = unstructured.NestedBool(item.Object, "spec", "allowPing")
		enabled, found, _ := unstructured.NestedBool(item.Object, "spec", "enabled")
		nic.Enabled = !found || enabled
		nic.ConfigureFirewall, _, _ = unstructured.NestedBool(item.Object, "spec", "configureFirewall")
		nic.Deleting = item.GetDeletionTimestamp() != nil
		nic.Track = status.Track{Generation: item.GetGeneration()}
		nic.Track.PrevGeneration, _, _ = unstructured.NestedInt64(item.Object, "status", "observedGeneration")
		nic.Track.PrevState, _, _ = unstructured.NestedString(item.Object, "status", "configState")
		nic.Track.PrevSince, _, _ = unstructured.NestedString(item.Object, "status", "pendingSince")
		nic.Track.PrevAppliedAt, _, _ = unstructured.NestedString(item.Object, "status", "appliedAt")
		advanced, hasAdvanced, _ := unstructured.NestedMap(item.Object, "spec", "advanced")
		if hasAdvanced && advanced != nil {
			readAdvanced(&nic.InterfaceSpec, item.Object)
		} else {
			nic.Node, _, _ = unstructured.NestedString(item.Object, "spec", "attachment", "node")
			nic.LeafInterface, _, _ = unstructured.NestedString(item.Object, "spec", "attachment", "interface")
			nic.VirtualNetwork, _, _ = unstructured.NestedString(item.Object, "spec", "attachment", "virtualNetwork")
			nic.BGPMode, _, _ = unstructured.NestedString(item.Object, "spec", "bgp", "mode")
			nic.LocalAS = nestedInt(item.Object, "spec", "bgp", "localAS")
			nic.PeerAS = nestedInt(item.Object, "spec", "bgp", "peerAS")
			nic.PeerIP, _, _ = unstructured.NestedString(item.Object, "spec", "bgp", "peerIP")
			if nic.BGPMode == "" && nic.LocalAS > 0 && nic.PeerAS > 0 {
				nic.BGPMode = "ebgp"
			}
			nic.DefaultMode, _, _ = unstructured.NestedString(item.Object, "spec", "defaultRoute", "mode")
			nic.DefaultNextHop, _, _ = unstructured.NestedString(item.Object, "spec", "defaultRoute", "firewallNextHop")
		}
		if nic.Node != "" && nic.LeafInterface != "" {
			nic.Attachment = nic.Node + "-" + nic.LeafInterface
		}
		out = append(out, nic)
	}
	return out, nil
}

// readAdvanced fills an Advanced Networking NIC. Its BGP is always eBGP.
func readAdvanced(nic *status.InterfaceSpec, obj map[string]any) {
	nic.Advanced = true
	nic.Node, _, _ = unstructured.NestedString(obj, "spec", "advanced", "node")
	nic.LeafInterface, _, _ = unstructured.NestedString(obj, "spec", "advanced", "interface")
	nic.LocalAS = nestedInt(obj, "spec", "advanced", "bgp", "localAS")
	nic.PeerAS = nestedInt(obj, "spec", "advanced", "bgp", "peerAS")
	if nic.LocalAS > 0 && nic.PeerAS > 0 {
		nic.BGPMode = "ebgp"
	}
	nic.Families, _, _ = unstructured.NestedStringSlice(obj, "spec", "advanced", "bgp", "families")
	nic.VTEP, _, _ = unstructured.NestedString(obj, "spec", "advanced", "vtepAddress")
	raw, _, _ := unstructured.NestedSlice(obj, "spec", "advanced", "services")
	for _, entry := range raw {
		row, ok := entry.(map[string]any)
		if !ok {
			continue
		}
		svc := status.Service{}
		svc.Tenant, _, _ = unstructured.NestedString(row, "tenant")
		svc.VirtualNetwork, _, _ = unstructured.NestedString(row, "virtualNetwork")
		svc.BridgeDomain, _, _ = unstructured.NestedString(row, "bridgeDomain")
		svc.ExpectedVNI = nestedInt(row, "vni")
		svc.Address, _, _ = unstructured.NestedString(row, "address")
		svc.AllowPing, _, _ = unstructured.NestedBool(row, "allowPing")
		if svc.VirtualNetwork != "" {
			nic.Services = append(nic.Services, svc)
		}
	}
}

// ResolveServices reads VNI, EVI, and route target for each service from
// the bridge domains of its virtual network. A service that cannot be
// resolved gets a Message and is not pushed.
func (s *Store) ResolveServices(ctx context.Context, namespace string, nic *status.InterfaceSpec) {
	for i := range nic.Services {
		svc := &nic.Services[i]
		list, err := s.dyn.Resource(bridgeDomainGVR).Namespace(namespace).List(ctx, metav1.ListOptions{
			LabelSelector: virtualNetworkLabel + "=" + svc.VirtualNetwork,
		})
		if err != nil {
			svc.Message = "read bridge domains: " + err.Error()
			continue
		}
		applyBridgeDomain(svc, list.Items)
	}
}

func applyBridgeDomain(svc *status.Service, items []unstructured.Unstructured) {
	var match *unstructured.Unstructured
	for i := range items {
		if svc.BridgeDomain == "" || items[i].GetName() == svc.BridgeDomain {
			if match != nil {
				svc.Message = "virtual network " + svc.VirtualNetwork + " has more than one bridge domain; set Bridge Domain"
				return
			}
			match = &items[i]
		}
	}
	if match == nil {
		svc.Message = "no bridge domain for virtual network " + svc.VirtualNetwork
		return
	}
	svc.BridgeDomain = match.GetName()
	svc.VNI = nestedInt(match.Object, "status", "vni")
	svc.EVI = nestedInt(match.Object, "status", "evi")
	target, _, _ := unstructured.NestedString(match.Object, "status", "exportTarget")
	svc.RouteTarget = strings.TrimPrefix(target, "target:")
	switch {
	case svc.VNI < 1 || svc.EVI < 1 || svc.RouteTarget == "":
		svc.Message = "bridge domain " + svc.BridgeDomain + " has no VNI, EVI, or route target yet"
	case svc.ExpectedVNI > 0 && svc.ExpectedVNI != svc.VNI:
		svc.Message = fmt.Sprintf("expected VNI %d, bridge domain %s has %d", svc.ExpectedVNI, svc.BridgeDomain, svc.VNI)
	}
}

// NicsFor returns the NICs that belong to one firewall in one namespace.
func NicsFor(items []Interface, namespace, firewall string) []status.InterfaceSpec {
	out := make([]status.InterfaceSpec, 0)
	for _, item := range items {
		if item.Namespace == namespace && item.Firewall == firewall {
			out = append(out, item.InterfaceSpec)
		}
	}
	return out
}

func (s *Store) list(ctx context.Context, gvr schema.GroupVersionResource, namespace string) (*unstructured.UnstructuredList, error) {
	if namespace == "" {
		return s.dyn.Resource(gvr).List(ctx, metav1.ListOptions{})
	}
	return s.dyn.Resource(gvr).Namespace(namespace).List(ctx, metav1.ListOptions{})
}

// UpsertReport writes the collector result. The report state script copies it
// onto the Firewall the UI reads.
func (s *Store) UpsertReport(ctx context.Context, namespace, name string, spec map[string]any) error {
	// Unstructured deep copies panic on Go int values such as a service VNI.
	raw, err := json.Marshal(spec)
	if err != nil {
		return err
	}
	spec = map[string]any{}
	if err := json.Unmarshal(raw, &spec); err != nil {
		return err
	}
	existing, err := s.dyn.Resource(reportGVR).Namespace(namespace).Get(ctx, name, metav1.GetOptions{})
	if apierrors.IsNotFound(err) {
		obj := &unstructured.Unstructured{Object: map[string]any{
			"apiVersion": group + "/" + version,
			"kind":       "FirewallReport",
			"metadata":   map[string]any{"name": name, "namespace": namespace},
			"spec":       spec,
		}}
		_, err = s.dyn.Resource(reportGVR).Namespace(namespace).Create(ctx, obj, metav1.CreateOptions{})
		return err
	}
	if err != nil {
		return err
	}
	if old, ok := existing.Object["spec"].(map[string]any); ok && !reportChanged(old, spec) {
		return nil
	}
	if err := unstructured.SetNestedMap(existing.Object, spec, "spec"); err != nil {
		return err
	}
	_, err = s.dyn.Resource(reportGVR).Namespace(namespace).Update(ctx, existing, metav1.UpdateOptions{})
	return err
}

// reportChanged is true when the report differs in more than lastChecked and
// events, or a new event is above informational. Every report write is an EDA
// transaction, and the firewalls log informational lines every minute or two,
// so lastChecked is the time of the last change, not the last poll.
func reportChanged(old, next map[string]any) bool {
	a, errA := json.Marshal(withoutVolatile(old))
	b, errB := json.Marshal(withoutVolatile(next))
	if errA != nil || errB != nil || string(a) != string(b) {
		return true
	}
	return newNotableEvent(old["events"], next["events"])
}

func withoutVolatile(spec map[string]any) map[string]any {
	out := make(map[string]any, len(spec))
	for k, v := range spec {
		if k != "lastChecked" && k != "events" {
			out[k] = v
		}
	}
	return out
}

// quietSeverity is the FortiGate and Palo Alto severities that do not trigger
// a report write on their own.
var quietSeverity = map[string]bool{"information": true, "informational": true, "debug": true}

func newNotableEvent(old, next any) bool {
	seen := map[string]bool{}
	for _, e := range eventKeys(old) {
		seen[e.key] = true
	}
	for _, e := range eventKeys(next) {
		if !seen[e.key] && !quietSeverity[strings.ToLower(e.severity)] {
			return true
		}
	}
	return false
}

type eventKey struct{ key, severity string }

func eventKeys(events any) []eventKey {
	rows, _ := events.([]any)
	out := make([]eventKey, 0, len(rows))
	for _, row := range rows {
		m, ok := row.(map[string]any)
		if !ok {
			continue
		}
		when, _ := m["time"].(string)
		severity, _ := m["severity"].(string)
		message, _ := m["message"].(string)
		out = append(out, eventKey{key: when + "|" + severity + "|" + message, severity: severity})
	}
	return out
}

// InventoryName is the FirewallInventory name for one port or tenant.
func InventoryName(firewall, kind, value string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(value) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		} else {
			b.WriteByte('-')
		}
	}
	return firewall + "-" + kind + "-" + strings.Trim(b.String(), "-")
}

// SyncInventory makes the FirewallInventory rows of one firewall match items,
// a map of type ("port" or "tenant") to values. The UI autocompletes the
// Firewall Interface name and tenant from these rows. A type with no values
// keeps its rows: every firewall has a port and a tenant, so empty means the
// read failed.
func (s *Store) SyncInventory(ctx context.Context, namespace, firewall string, items map[string][]string) error {
	want := map[string][2]string{}
	for kind, values := range items {
		if len(values) == 0 {
			continue
		}
		for _, value := range values {
			want[InventoryName(firewall, kind, value)] = [2]string{kind, value}
		}
	}
	client := s.dyn.Resource(inventoryGVR).Namespace(namespace)
	list, err := client.List(ctx, metav1.ListOptions{LabelSelector: firewallLabel + "=" + firewall})
	if err != nil {
		return err
	}
	var errs []error
	for _, item := range list.Items {
		if _, ok := want[item.GetName()]; ok {
			delete(want, item.GetName())
			continue
		}
		kind, _, _ := unstructured.NestedString(item.Object, "spec", "type")
		if len(items[kind]) == 0 {
			continue
		}
		if err := client.Delete(ctx, item.GetName(), metav1.DeleteOptions{}); err != nil && !apierrors.IsNotFound(err) {
			errs = append(errs, err)
		}
	}
	for name, row := range want {
		obj := &unstructured.Unstructured{Object: map[string]any{
			"apiVersion": group + "/" + version,
			"kind":       "FirewallInventory",
			"metadata": map[string]any{
				"name": name, "namespace": namespace,
				"labels": map[string]any{firewallLabel: firewall},
			},
			"spec": map[string]any{"firewall": firewall, "type": row[0], "value": row[1]},
		}}
		if _, err := client.Create(ctx, obj, metav1.CreateOptions{}); err != nil && !apierrors.IsAlreadyExists(err) {
			errs = append(errs, err)
		}
	}
	return errors.Join(errs...)
}

// Secret reads username and password. An empty name returns empty credentials.
func (s *Store) Secret(ctx context.Context, namespace, name string) (string, string, error) {
	if name == "" {
		return "", "", nil
	}
	obj, err := s.dyn.Resource(secretGVR).Namespace(namespace).Get(ctx, name, metav1.GetOptions{})
	if err != nil {
		return "", "", err
	}
	data, _, _ := unstructured.NestedStringMap(obj.Object, "data")
	user, err := decode(data["username"])
	if err != nil {
		return "", "", err
	}
	pass, err := decode(data["password"])
	if err != nil {
		return "", "", err
	}
	return user, pass, nil
}

func nestedInt(obj map[string]any, fields ...string) int {
	v, found, err := unstructured.NestedFieldNoCopy(obj, fields...)
	if !found || err != nil || v == nil {
		return 0
	}
	switch n := v.(type) {
	case int:
		return n
	case int32:
		return int(n)
	case int64:
		return int(n)
	case float64:
		return int(n)
	default:
		return 0
	}
}

func decode(v string) (string, error) {
	if v == "" {
		return "", nil
	}
	raw, err := base64.StdEncoding.DecodeString(v)
	return string(raw), err
}

// WriteFirewallStatus patches Firewall.status and optionally the state db.
func (s *Store) WriteFirewallStatus(ctx context.Context, namespace, name string, st status.FirewallStatus) error {
	return s.writeStatus(ctx, firewallGVR, "Firewall", namespace, name, st)
}

// WriteInterfaceStatus patches FirewallInterface.status.
func (s *Store) WriteInterfaceStatus(ctx context.Context, namespace, name string, st status.InterfaceStatus) error {
	return s.writeStatus(ctx, ifaceGVR, "FirewallInterface", namespace, name, st)
}

func (s *Store) writeStatus(ctx context.Context, gvr schema.GroupVersionResource, kind, namespace, name string, body any) error {
	obj, err := s.dyn.Resource(gvr).Namespace(namespace).Get(ctx, name, metav1.GetOptions{})
	if err != nil {
		return err
	}
	encoded, err := json.Marshal(body)
	if err != nil {
		return err
	}
	var statusMap map[string]any
	if err := json.Unmarshal(encoded, &statusMap); err != nil {
		return err
	}
	if err := unstructured.SetNestedMap(obj.Object, statusMap, "status"); err != nil {
		return err
	}
	if _, err := s.dyn.Resource(gvr).Namespace(namespace).UpdateStatus(ctx, obj, metav1.UpdateOptions{}); err != nil {
		return err
	}
	path := StatusPath(namespace, kind, name)
	s.log.Info("published status", "jspath", path, "name", name)
	if os.Getenv("FWSTATUS_STATE_DB") == "1" {
		if err := state.Update(path, body); err != nil {
			s.log.Warn("state db update", "jspath", path, "err", err.Error())
		}
	}
	return nil
}

// Annotation reads one annotation from a Firewall.
func (s *Store) Annotation(ctx context.Context, namespace, name, key string) (string, error) {
	obj, err := s.dyn.Resource(firewallGVR).Namespace(namespace).Get(ctx, name, metav1.GetOptions{})
	if err != nil {
		return "", err
	}
	return obj.GetAnnotations()[key], nil
}

// SetAnnotation writes one annotation on a Firewall. An empty value removes it.
func (s *Store) SetAnnotation(ctx context.Context, namespace, name, key, value string) error {
	return s.retryUpdate(ctx, firewallGVR, namespace, name, func(obj *unstructured.Unstructured) error {
		ann := obj.GetAnnotations()
		if ann == nil {
			ann = map[string]string{}
		}
		if value == "" {
			if _, ok := ann[key]; !ok {
				return errUnchanged
			}
			delete(ann, key)
		} else if ann[key] == value {
			return errUnchanged
		} else {
			ann[key] = value
		}
		obj.SetAnnotations(ann)
		return nil
	})
}

// EnsureFinalizer adds the vendor finalizer unless the interface is already deleting.
func (s *Store) EnsureFinalizer(ctx context.Context, namespace, name, finalizer string) error {
	return s.retryUpdate(ctx, ifaceGVR, namespace, name, func(obj *unstructured.Unstructured) error {
		if obj.GetDeletionTimestamp() != nil {
			return errUnchanged
		}
		for _, existing := range obj.GetFinalizers() {
			if existing == finalizer {
				return errUnchanged
			}
		}
		obj.SetFinalizers(append(obj.GetFinalizers(), finalizer))
		return nil
	})
}

// RemoveFinalizer lets a deleted FirewallInterface finish deleting.
func (s *Store) RemoveFinalizer(ctx context.Context, namespace, name, finalizer string) error {
	return s.retryUpdate(ctx, ifaceGVR, namespace, name, func(obj *unstructured.Unstructured) error {
		next := make([]string, 0, len(obj.GetFinalizers()))
		found := false
		for _, existing := range obj.GetFinalizers() {
			if existing == finalizer {
				found = true
				continue
			}
			next = append(next, existing)
		}
		if !found {
			return errUnchanged
		}
		obj.SetFinalizers(next)
		return nil
	})
}

func (s *Store) retryUpdate(ctx context.Context, gvr schema.GroupVersionResource, namespace, name string, mutate func(*unstructured.Unstructured) error) error {
	var last error
	for range 3 {
		obj, err := s.dyn.Resource(gvr).Namespace(namespace).Get(ctx, name, metav1.GetOptions{})
		if err != nil {
			return err
		}
		if err := mutate(obj); err != nil {
			if errors.Is(err, errUnchanged) {
				return nil
			}
			return err
		}
		if _, err = s.dyn.Resource(gvr).Namespace(namespace).Update(ctx, obj, metav1.UpdateOptions{}); err == nil {
			return nil
		} else if apierrors.IsConflict(err) {
			last = err
			continue
		} else {
			return err
		}
	}
	return last
}
