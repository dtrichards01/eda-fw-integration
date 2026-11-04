package edkstore

import (
	"context"
	"encoding/json"
	"net/netip"

	apierrors "k8s.io/apimachinery/pkg/api/errors"
	"k8s.io/apimachinery/pkg/api/meta"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"
	"k8s.io/apimachinery/pkg/runtime/schema"

	"github.com/eda-labs/firewall/internal/policy"
)

var (
	policyReportGVR      = schema.GroupVersionResource{Group: group, Version: version, Resource: "firewallpolicyreports"}
	virtualNetworkGVR    = schema.GroupVersionResource{Group: "services.eda.nokia.com", Version: "v2", Resource: "virtualnetworks"}
	groupTagGVR          = schema.GroupVersionResource{Group: "microsegmentation.eda.nokia.com", Version: "v1alpha1", Resource: "grouptags"}
	associationPolicyGVR = schema.GroupVersionResource{Group: "microsegmentation.eda.nokia.com", Version: "v1alpha1", Resource: "associationpolicies"}
)

// PolicyView reads the virtual networks, their IRB and routed subnets, and the
// operator's GroupTags and AssociationPolicies in a namespace.
// GroupTagsReadable is false when the Microsegmentation App CRDs are not
// installed or a list fails.
func (s *Store) PolicyView(ctx context.Context, namespace string) (policy.EDAView, error) {
	view := policy.EDAView{VirtualNetworks: map[string]bool{}, GroupTags: map[string]bool{}, Attachments: map[string]policy.Attachment{},
		Routers: map[string][]policy.Router{}, TagTargets: map[string][]string{}, TagSelectors: map[string]bool{}}
	vnets, err := s.dyn.Resource(virtualNetworkGVR).Namespace(namespace).List(ctx, metav1.ListOptions{})
	if err != nil {
		return view, err
	}
	for _, item := range vnets.Items {
		view.VirtualNetworks[item.GetName()] = true
		view.Subnets = append(view.Subnets, subnets(item.GetName(), item.Object)...)
		for key, a := range attachments(item.GetName(), item.Object) {
			view.Attachments[key] = a
		}
		view.Routers[item.GetName()] = routers(item.Object)
	}
	tags, err := s.dyn.Resource(groupTagGVR).Namespace(namespace).List(ctx, metav1.ListOptions{})
	if err != nil {
		if !apierrors.IsNotFound(err) && !meta.IsNoMatchError(err) {
			s.log.Warn("list grouptags", "namespace", namespace, "err", err.Error())
		}
		return view, nil
	}
	for _, item := range tags.Items {
		view.GroupTags[item.GetName()] = true
	}
	assocs, err := s.dyn.Resource(associationPolicyGVR).Namespace(namespace).List(ctx, metav1.ListOptions{})
	if err != nil {
		s.log.Warn("list associationpolicies", "namespace", namespace, "err", err.Error())
		return view, nil
	}
	for _, item := range assocs.Items {
		AssociationTargets(item.Object, view.TagTargets, view.TagSelectors)
	}
	view.GroupTagsReadable = true
	return view, nil
}

// attachmentKinds maps the VirtualNetwork and AssociationPolicy list fields
// to the policy.EDAView Attachments key prefix.
var attachmentKinds = map[string]string{
	"vlans": "vlan", "bridgeInterfaces": "bridgeinterface", "irbInterfaces": "irbinterface", "routedInterfaces": "routedinterface",
}

// AssociationTargets adds the targets of one AssociationPolicy to targets,
// keyed by GroupTag, as policy.EDAView Attachments keys. A GroupTag also
// associated by selector or static route goes in unchecked: those do not map
// to the subnets the member check uses.
func AssociationTargets(obj map[string]any, targets map[string][]string, unchecked map[string]bool) {
	entries, _, _ := unstructured.NestedSlice(obj, "spec", "associationPolicyEntries")
	for _, entry := range entries {
		row, ok := entry.(map[string]any)
		if !ok {
			continue
		}
		tags, _, _ := unstructured.NestedStringSlice(row, "groupTagNames")
		at, _, _ := unstructured.NestedMap(row, "associationTargets")
		for _, tag := range tags {
			for field, kind := range attachmentKinds {
				names, _, _ := unstructured.NestedStringSlice(at, field)
				for _, name := range names {
					targets[tag] = append(targets[tag], kind+"/"+name)
				}
			}
			for field, value := range at {
				if _, ok := attachmentKinds[field]; !ok {
					if list, ok := value.([]any); ok && len(list) > 0 {
						unchecked[tag] = true
					}
				}
			}
		}
	}
}

// subnets are the IPv4 IRB and routed-interface prefixes in a VirtualNetwork
// spec.
func subnets(vnet string, obj map[string]any) []policy.Subnet {
	out := irbSubnets(vnet, obj)
	rows, _, _ := unstructured.NestedSlice(obj, "spec", "routedInterfaces")
	for _, entry := range rows {
		row, ok := entry.(map[string]any)
		if !ok {
			continue
		}
		name, _, _ := unstructured.NestedString(row, "name")
		router, _, _ := unstructured.NestedString(row, "spec", "router")
		addrs, _, _ := unstructured.NestedSlice(row, "spec", "ipv4Addresses")
		for _, a := range addrs {
			addr, ok := a.(map[string]any)
			if !ok {
				continue
			}
			raw, _, _ := unstructured.NestedString(addr, "ipPrefix")
			prefix, err := netip.ParsePrefix(raw)
			if err != nil || name == "" {
				continue
			}
			out = append(out, policy.Subnet{VirtualNetwork: vnet, Attachment: "routedinterface/" + name, Prefix: prefix.Masked(),
				Gateway: "routedinterface/" + name, Router: router})
		}
	}
	return out
}

// irbSubnets are the IPv4 IRB prefixes in a VirtualNetwork spec.
func irbSubnets(vnet string, obj map[string]any) []policy.Subnet {
	var out []policy.Subnet
	irbs, _, _ := unstructured.NestedSlice(obj, "spec", "irbInterfaces")
	for _, entry := range irbs {
		irb, ok := entry.(map[string]any)
		if !ok {
			continue
		}
		name, _, _ := unstructured.NestedString(irb, "name")
		router, _, _ := unstructured.NestedString(irb, "spec", "router")
		gateway := ""
		if name != "" {
			gateway = "irbinterface/" + name
		}
		bd, _, _ := unstructured.NestedString(irb, "spec", "bridgeDomain")
		addrs, _, _ := unstructured.NestedSlice(irb, "spec", "ipAddresses")
		for _, a := range addrs {
			row, ok := a.(map[string]any)
			if !ok {
				continue
			}
			raw, _, _ := unstructured.NestedString(row, "ipv4Address", "ipPrefix")
			prefix, err := netip.ParsePrefix(raw)
			if err != nil {
				continue
			}
			out = append(out, policy.Subnet{VirtualNetwork: vnet, BridgeDomain: bd, Prefix: prefix.Masked(), Gateway: gateway, Router: router})
		}
	}
	return out
}

// attachments are the VLANs, bridge interfaces, IRB interfaces and routed
// interfaces in a VirtualNetwork spec, keyed "vlan/<name>",
// "bridgeinterface/<name>", "irbinterface/<name>" and
// "routedinterface/<name>".
func attachments(vnet string, obj map[string]any) map[string]policy.Attachment {
	out := map[string]policy.Attachment{}
	for field, kind := range attachmentKinds {
		rows, _, _ := unstructured.NestedSlice(obj, "spec", field)
		for _, entry := range rows {
			row, ok := entry.(map[string]any)
			if !ok {
				continue
			}
			name, _, _ := unstructured.NestedString(row, "name")
			bd, _, _ := unstructured.NestedString(row, "spec", "bridgeDomain")
			if name != "" {
				out[kind+"/"+name] = policy.Attachment{VirtualNetwork: vnet, BridgeDomain: bd}
			}
		}
	}
	return out
}

// routers are the inline routers of a VirtualNetwork spec with their type.
func routers(obj map[string]any) []policy.Router {
	var out []policy.Router
	rows, _, _ := unstructured.NestedSlice(obj, "spec", "routers")
	for _, entry := range rows {
		row, ok := entry.(map[string]any)
		if !ok {
			continue
		}
		name, _, _ := unstructured.NestedString(row, "name")
		kind, _, _ := unstructured.NestedString(row, "spec", "type")
		if name != "" {
			out = append(out, policy.Router{Name: name, Type: kind})
		}
	}
	return out
}

// PolicyReport is the current report spec and what the report state intent
// last wrote to its status.
type PolicyReport struct {
	Spec map[string]any
	// CommittedGeneration and CommittedHash only move when EDA committed the
	// report, so a refused transaction leaves them behind.
	CommittedGeneration string
	CommittedHash       string
}

// PolicyReport returns the current report, or nil when there is none.
func (s *Store) PolicyReport(ctx context.Context, namespace, name string) (*PolicyReport, error) {
	existing, err := s.dyn.Resource(policyReportGVR).Namespace(namespace).Get(ctx, name, metav1.GetOptions{})
	if apierrors.IsNotFound(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	out := &PolicyReport{}
	out.Spec, _ = existing.Object["spec"].(map[string]any)
	out.CommittedGeneration, _, _ = unstructured.NestedString(existing.Object, "status", "generation")
	out.CommittedHash, _, _ = unstructured.NestedString(existing.Object, "status", "derivedHash")
	return out, nil
}

// DeletePolicyReport removes a report whose firewall is gone. Its derived
// policy goes with it.
func (s *Store) DeletePolicyReport(ctx context.Context, namespace, name string) error {
	err := s.dyn.Resource(policyReportGVR).Namespace(namespace).Delete(ctx, name, metav1.DeleteOptions{})
	if apierrors.IsNotFound(err) {
		return nil
	}
	return err
}

// ListPolicyReports returns the reports in a namespace as namespace/name.
func (s *Store) ListPolicyReports(ctx context.Context, namespace string) ([]string, error) {
	list, err := s.list(ctx, policyReportGVR, namespace)
	if err != nil {
		return nil, err
	}
	out := make([]string, 0, len(list.Items))
	for _, item := range list.Items {
		out = append(out, item.GetNamespace()+"/"+item.GetName())
	}
	return out, nil
}

// UpsertPolicyReport writes the report only when more than capturedAt
// changed. Every write is an EDA transaction.
func (s *Store) UpsertPolicyReport(ctx context.Context, namespace, name string, report policy.Report) error {
	raw, err := json.Marshal(report)
	if err != nil {
		return err
	}
	spec := map[string]any{}
	if err := json.Unmarshal(raw, &spec); err != nil {
		return err
	}
	client := s.dyn.Resource(policyReportGVR).Namespace(namespace)
	existing, err := client.Get(ctx, name, metav1.GetOptions{})
	if apierrors.IsNotFound(err) {
		obj := &unstructured.Unstructured{Object: map[string]any{
			"apiVersion": group + "/" + version,
			"kind":       "FirewallPolicyReport",
			"metadata": map[string]any{
				"name": name, "namespace": namespace,
				"labels": map[string]any{firewallLabel: report.Firewall},
			},
			"spec": spec,
		}}
		_, err = client.Create(ctx, obj, metav1.CreateOptions{})
		return err
	}
	if err != nil {
		return err
	}
	if old, ok := existing.Object["spec"].(map[string]any); ok && !PolicyReportChanged(old, spec) {
		return nil
	}
	if err := unstructured.SetNestedMap(existing.Object, spec, "spec"); err != nil {
		return err
	}
	_, err = client.Update(ctx, existing, metav1.UpdateOptions{})
	return err
}

// PolicyReportChanged ignores capturedAt, so an unchanged source makes no write.
func PolicyReportChanged(old, next map[string]any) bool {
	strip := func(m map[string]any) map[string]any {
		out := make(map[string]any, len(m))
		for k, v := range m {
			if k != "capturedAt" {
				out[k] = v
			}
		}
		return out
	}
	a, errA := json.Marshal(strip(old))
	b, errB := json.Marshal(strip(next))
	return errA != nil || errB != nil || string(a) != string(b)
}
