package probe

import (
	"context"
	"fmt"
	"strings"
)

// PolicyXML is one read of the committed Palo Alto security policy for a
// vsys: the running config sections, runtime group membership, and the config
// version before and after the reads. Failed holds the sections that did not
// read, with the error. Nothing here is written to the firewall.
type PolicyXML struct {
	RevisionBefore string
	RevisionAfter  string
	Sections       map[string]string
	Failed         map[string]string
}

// PolicySections are the running config xpaths under the vsys, by section name.
var PolicySections = []struct{ Name, Path string }{
	{"rules", "/rulebase/security/rules"},
	{"tags", "/tag"},
	{"address", "/address"},
	{"address-group", "/address-group"},
	{"service", "/service"},
	{"service-group", "/service-group"},
}

const (
	panAuditCmd      = "<show><config><audit><info></info></audit></config></show>"
	panDAGRuntimeCmd = "<show><object><dynamic-address-group><all></all></dynamic-address-group></object></show>"
	panRegisteredCmd = "<show><object><registered-ip><all></all></registered-ip></object></show>"
)

// ReadPaloAltoPolicy reads the policy snapshot for one vsys. action=show is
// the running config, so an uncommitted candidate is never read.
func ReadPaloAltoPolicy(ctx context.Context, target Target, vsys string) (PolicyXML, error) {
	out := PolicyXML{Sections: map[string]string{}, Failed: map[string]string{}}
	if target.Vendor != "paloalto" {
		return out, fmt.Errorf("policy discovery supports paloalto only")
	}
	if target.Username == "" || target.Password == "" {
		return out, fmt.Errorf("API credentials required")
	}
	for _, r := range vsys {
		if !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9') {
			return out, fmt.Errorf("vsys %q: want lowercase letters and digits", vsys)
		}
	}
	client, err := apiClient(target)
	if err != nil {
		return out, err
	}
	key, err := panKey(ctx, client, target)
	if err != nil {
		return out, err
	}
	before, err := panOp(ctx, client, target, key, panAuditCmd)
	if err != nil {
		return out, fmt.Errorf("config version: %w", err)
	}
	out.RevisionBefore = PanConfigVersion(before)
	base := panRoot + "/vsys/entry[@name='" + panVsys(vsys) + "']"
	for _, s := range PolicySections {
		body, err := panConfig(ctx, client, target, key, "show", base+s.Path, "")
		if err != nil && !panNoSuchNode(body) {
			out.Failed[s.Name] = err.Error()
			continue
		}
		out.Sections[s.Name] = body
	}
	for name, xpath := range map[string]string{"shared": "/config/shared"} {
		body, err := panConfig(ctx, client, target, key, "show", xpath, "")
		if err != nil && !panNoSuchNode(body) {
			out.Failed[name] = err.Error()
			continue
		}
		out.Sections[name] = body
	}
	for name, cmd := range map[string]string{"dag-runtime": panDAGRuntimeCmd, "registered-ip": panRegisteredCmd} {
		body, err := panOp(ctx, client, target, key, cmd)
		if err != nil {
			out.Failed[name] = err.Error()
			continue
		}
		out.Sections[name] = body
	}
	after, err := panOp(ctx, client, target, key, panAuditCmd)
	if err != nil {
		out.Failed["revision-after"] = err.Error()
	} else {
		out.RevisionAfter = PanConfigVersion(after)
	}
	return out, nil
}

// panNoSuchNode is an empty section: the vsys has no object of that type.
func panNoSuchNode(body string) bool {
	return strings.Contains(body, "No such node")
}

// PanConfigVersion is the highest config audit version. Each commit that
// changes the running config adds one.
func PanConfigVersion(body string) string {
	best := -1
	rest := body
	for {
		i := strings.Index(rest, `<entry name="`)
		if i < 0 {
			break
		}
		rest = rest[i+len(`<entry name="`):]
		end := strings.IndexByte(rest, '"')
		if end < 0 {
			break
		}
		n := 0
		ok := end > 0
		for _, r := range rest[:end] {
			if r < '0' || r > '9' {
				ok = false
				break
			}
			n = n*10 + int(r-'0')
		}
		if ok && n > best {
			best = n
		}
	}
	if best < 0 {
		return ""
	}
	return fmt.Sprint(best)
}
