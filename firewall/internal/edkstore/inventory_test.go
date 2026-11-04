package edkstore

import (
	"context"
	"sort"
	"strings"
	"testing"

	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/apimachinery/pkg/runtime/schema"
	"k8s.io/client-go/dynamic/fake"
)

func inventoryNames(t *testing.T, s *Store) string {
	t.Helper()
	list, err := s.dyn.Resource(inventoryGVR).Namespace("ns").List(context.Background(), metav1.ListOptions{})
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, item := range list.Items {
		names = append(names, item.GetName())
	}
	sort.Strings(names)
	return strings.Join(names, ",")
}

func TestInventoryName(t *testing.T) {
	if got := InventoryName("palo-alto", "port", "ethernet1/1"); got != "palo-alto-port-ethernet1-1" {
		t.Fatal(got)
	}
	if got := InventoryName("fortigate-1", "tenant", "root"); got != "fortigate-1-tenant-root" {
		t.Fatal(got)
	}
}

func TestUpsertReportAcceptsGoInts(t *testing.T) {
	gvrs := map[schema.GroupVersionResource]string{reportGVR: "FirewallReportList"}
	s := &Store{dyn: fake.NewSimpleDynamicClientWithCustomListKinds(runtime.NewScheme(), gvrs)}
	ctx := context.Background()
	spec := map[string]any{"firewall": "fg", "interfaces": []any{map[string]any{"services": []any{map[string]any{"vni": 200}}}}}
	for range 2 {
		if err := s.UpsertReport(ctx, "ns", "fg", spec); err != nil {
			t.Fatal(err)
		}
	}
}

func TestListFirewallsReadsThePolicySwitches(t *testing.T) {
	fw := func(name string, spec map[string]any) *unstructured.Unstructured {
		return &unstructured.Unstructured{Object: map[string]any{
			"apiVersion": group + "/" + version, "kind": "Firewall",
			"metadata": map[string]any{"name": name, "namespace": "ns"},
			"spec":     spec,
		}}
	}
	dyn := fake.NewSimpleDynamicClientWithCustomListKinds(runtime.NewScheme(),
		map[schema.GroupVersionResource]string{firewallGVR: "FirewallList"},
		fw("palo-alto", map[string]any{"vendor": "paloalto", "policyReport": "Enabled", "policyGeneration": "Enabled"}),
		fw("fortigate", map[string]any{"vendor": "fortinet", "policyReport": "Disabled", "policyGeneration": "Enabled"}),
		fw("fortigate-2", map[string]any{"vendor": "fortinet"}))
	list, err := (&Store{dyn: dyn}).ListFirewalls(context.Background(), "ns")
	if err != nil {
		t.Fatal(err)
	}
	got := map[string][2]bool{}
	for _, f := range list {
		got[f.Name] = [2]bool{f.PolicyReport, f.PolicyGeneration}
	}
	if got["palo-alto"] != [2]bool{true, true} || got["fortigate"] != [2]bool{false, true} || got["fortigate-2"] != [2]bool{false, false} {
		t.Fatalf("%v", got)
	}
}

func TestSyncInventory(t *testing.T) {
	scheme := runtime.NewScheme()
	gvk := schema.GroupVersionKind{Group: group, Version: version, Kind: "FirewallInventoryList"}
	dyn := fake.NewSimpleDynamicClientWithCustomListKinds(scheme, map[schema.GroupVersionResource]string{inventoryGVR: gvk.Kind})
	s := &Store{dyn: dyn}
	ctx := context.Background()

	if err := s.SyncInventory(ctx, "ns", "fg", map[string][]string{"port": {"port1", "port2"}, "tenant": {"root"}}); err != nil {
		t.Fatal(err)
	}
	if got := inventoryNames(t, s); got != "fg-port-port1,fg-port-port2,fg-tenant-root" {
		t.Fatalf("first sync %s", got)
	}
	if err := s.SyncInventory(ctx, "ns", "fg", map[string][]string{"port": {"port2", "port3"}}); err != nil {
		t.Fatal(err)
	}
	if got := inventoryNames(t, s); got != "fg-port-port2,fg-port-port3,fg-tenant-root" {
		t.Fatalf("second sync kept tenant on empty read %s", got)
	}
}
