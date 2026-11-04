package edkstore

import (
	"reflect"
	"testing"
)

func TestAssociationTargetsAreKeyedByGroupTag(t *testing.T) {
	obj := map[string]any{"spec": map[string]any{"associationPolicyEntries": []any{
		map[string]any{
			"groupTagNames":      []any{"eda-red"},
			"associationTargets": map[string]any{"vlans": []any{"pan-inside"}, "irbInterfaces": []any{"pan-inside-irb"}},
		},
		map[string]any{
			"groupTagNames": []any{"eda-blue"},
			"associationTargets": map[string]any{
				"bridgeInterfaces": []any{"bi-1"},
				"vlanSelectors":    []any{"eda.nokia.com/role=web"},
				"staticRoutes":     []any{},
			},
		},
	}}}
	targets, unchecked := map[string][]string{}, map[string]bool{}
	AssociationTargets(obj, targets, unchecked)
	if !reflect.DeepEqual(targets["eda-red"], []string{"vlan/pan-inside", "irbinterface/pan-inside-irb"}) &&
		!reflect.DeepEqual(targets["eda-red"], []string{"irbinterface/pan-inside-irb", "vlan/pan-inside"}) {
		t.Fatalf("red %v", targets["eda-red"])
	}
	if !reflect.DeepEqual(targets["eda-blue"], []string{"bridgeinterface/bi-1"}) {
		t.Fatalf("blue %v", targets["eda-blue"])
	}
	if unchecked["eda-red"] || !unchecked["eda-blue"] {
		t.Fatalf("a selector cannot be checked, an empty list is no target: %v", unchecked)
	}
	routed := map[string]any{"spec": map[string]any{"associationPolicyEntries": []any{map[string]any{
		"groupTagNames": []any{"eda-transit"}, "associationTargets": map[string]any{"routedInterfaces": []any{"pan-inside-transit"}},
	}}}}
	AssociationTargets(routed, targets, unchecked)
	if !reflect.DeepEqual(targets["eda-transit"], []string{"routedinterface/pan-inside-transit"}) || unchecked["eda-transit"] {
		t.Fatalf("a routed interface is a checked target: %v %v", targets["eda-transit"], unchecked)
	}
}

func TestSubnetsIncludeRoutedInterfaces(t *testing.T) {
	obj := map[string]any{"spec": map[string]any{
		"irbInterfaces": []any{map[string]any{"name": "gw", "spec": map[string]any{"bridgeDomain": "bd",
			"ipAddresses": []any{map[string]any{"node": "leaf-1", "ipv4Address": map[string]any{"ipPrefix": "10.31.1.1/24"}}}}}},
		"routedInterfaces": []any{map[string]any{"name": "transit", "spec": map[string]any{
			"ipv4Addresses": []any{map[string]any{"ipPrefix": "10.31.11.1/30"}}}}},
	}}
	got := subnets("vn", obj)
	if len(got) != 2 || got[0].BridgeDomain != "bd" || got[0].Prefix.String() != "10.31.1.0/24" ||
		got[1].Attachment != "routedinterface/transit" || got[1].Prefix.String() != "10.31.11.0/30" {
		t.Fatalf("subnets %+v", got)
	}
	if a, ok := attachments("vn", obj)["routedinterface/transit"]; !ok || a.VirtualNetwork != "vn" || a.BridgeDomain != "" {
		t.Fatalf("attachments %+v", attachments("vn", obj))
	}
}
