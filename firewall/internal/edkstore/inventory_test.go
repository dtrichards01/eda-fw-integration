package edkstore

import (
	"context"
	"sort"
	"strings"
	"testing"

	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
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
