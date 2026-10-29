package edkstore

import "testing"

func TestStatusPath(t *testing.T) {
	got := StatusPath("clab-pan-d3l", "Firewall", "palo-alto")
	want := `.namespace{.name=="clab-pan-d3l"}.resources.cr.firewall_eda_labs.v1alpha1.firewall{.name=="palo-alto"}.status`
	if got != want {
		t.Fatalf("path %s", got)
	}
}
