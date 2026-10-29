package edkstore

import (
	"strings"
	"testing"

	"k8s.io/apimachinery/pkg/apis/meta/v1/unstructured"

	"github.com/eda-labs/firewall/internal/status"
)

func bridge(name string, vni, evi int64, target string) unstructured.Unstructured {
	return unstructured.Unstructured{Object: map[string]any{
		"metadata": map[string]any{"name": name},
		"status":   map[string]any{"vni": vni, "evi": evi, "exportTarget": target},
	}}
}

func TestBridgeDomainSuppliesVNIAndTarget(t *testing.T) {
	svc := status.Service{VirtualNetwork: "fg2-local", ExpectedVNI: 208}
	applyBridgeDomain(&svc, []unstructured.Unstructured{bridge("fg2-local", 208, 108, "target:1:108")})
	if !svc.Ready() || svc.BridgeDomain != "fg2-local" || svc.EVI != 108 || svc.RouteTarget != "1:108" {
		t.Fatalf("service %#v", svc)
	}
}

func TestBridgeDomainVNIMismatch(t *testing.T) {
	svc := status.Service{VirtualNetwork: "fg2-local", ExpectedVNI: 210}
	applyBridgeDomain(&svc, []unstructured.Unstructured{bridge("fg2-local", 208, 108, "target:1:108")})
	if svc.Ready() || !strings.Contains(svc.Message, "expected VNI 210") {
		t.Fatalf("service %#v", svc)
	}
}

func TestBridgeDomainNeedsAChoice(t *testing.T) {
	two := []unstructured.Unstructured{bridge("a", 1, 1, "target:1:1"), bridge("b", 2, 2, "target:1:2")}
	svc := status.Service{VirtualNetwork: "multi"}
	applyBridgeDomain(&svc, two)
	if svc.Ready() || !strings.Contains(svc.Message, "set Bridge Domain") {
		t.Fatalf("service %#v", svc)
	}
	svc = status.Service{VirtualNetwork: "multi", BridgeDomain: "b"}
	applyBridgeDomain(&svc, two)
	if !svc.Ready() || svc.VNI != 2 {
		t.Fatalf("chosen %#v", svc)
	}
	svc = status.Service{VirtualNetwork: "none"}
	applyBridgeDomain(&svc, nil)
	if svc.Ready() || !strings.Contains(svc.Message, "no bridge domain") {
		t.Fatalf("missing %#v", svc)
	}
}
