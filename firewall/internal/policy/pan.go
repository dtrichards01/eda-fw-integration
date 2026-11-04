package policy

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"encoding/xml"
	"fmt"
	"sort"
	"strings"
)

type panMembers struct {
	Member []string `xml:"member"`
}

func (m panMembers) list() []string {
	out := make([]string, 0, len(m.Member))
	for _, v := range m.Member {
		if v = strings.TrimSpace(v); v != "" {
			out = append(out, v)
		}
	}
	return out
}

type panElement struct {
	XMLName xml.Name
}

type panRule struct {
	Name              string       `xml:"name,attr"`
	UUID              string       `xml:"uuid,attr"`
	From              panMembers   `xml:"from"`
	To                panMembers   `xml:"to"`
	Source            panMembers   `xml:"source"`
	Destination       panMembers   `xml:"destination"`
	SourceUser        panMembers   `xml:"source-user"`
	Category          panMembers   `xml:"category"`
	Application       panMembers   `xml:"application"`
	Service           panMembers   `xml:"service"`
	SourceHIP         panMembers   `xml:"source-hip"`
	DestinationHIP    panMembers   `xml:"destination-hip"`
	Tag               panMembers   `xml:"tag"`
	Action            string       `xml:"action"`
	Disabled          string       `xml:"disabled"`
	NegateSource      string       `xml:"negate-source"`
	NegateDestination string       `xml:"negate-destination"`
	Schedule          string       `xml:"schedule"`
	RuleType          string       `xml:"rule-type"`
	ProfileSetting    *panElement  `xml:"profile-setting"`
	Other             []panElement `xml:",any"`
}

type panAddress struct {
	Name     string     `xml:"name,attr"`
	Netmask  string     `xml:"ip-netmask"`
	Range    string     `xml:"ip-range"`
	FQDN     string     `xml:"fqdn"`
	Wildcard string     `xml:"ip-wildcard"`
	Tag      panMembers `xml:"tag"`
}

type panGroup struct {
	Name    string      `xml:"name,attr"`
	Static  *panMembers `xml:"static"`
	Dynamic *struct {
		Filter string `xml:"filter"`
	} `xml:"dynamic"`
}

type panPorts struct {
	Port       string `xml:"port"`
	SourcePort string `xml:"source-port"`
}

type panService struct {
	Name     string `xml:"name,attr"`
	Protocol struct {
		TCP  *panPorts `xml:"tcp"`
		UDP  *panPorts `xml:"udp"`
		SCTP *panPorts `xml:"sctp"`
	} `xml:"protocol"`
}

type panServiceGroup struct {
	Name    string     `xml:"name,attr"`
	Members panMembers `xml:"members"`
}

type panNamed struct {
	Name string `xml:"name,attr"`
}

// panObjects holds every object path the vsys and shared sections use. Each
// section body fills only its own paths.
type panObjects struct {
	Status              string            `xml:"status,attr"`
	Rules               []panRule         `xml:"result>rules>entry"`
	Tags                []panNamed        `xml:"result>tag>entry"`
	Addresses           []panAddress      `xml:"result>address>entry"`
	Groups              []panGroup        `xml:"result>address-group>entry"`
	Services            []panService      `xml:"result>service>entry"`
	ServiceGroups       []panServiceGroup `xml:"result>service-group>entry"`
	SharedTags          []panNamed        `xml:"result>shared>tag>entry"`
	SharedAddresses     []panAddress      `xml:"result>shared>address>entry"`
	SharedGroups        []panGroup        `xml:"result>shared>address-group>entry"`
	SharedServices      []panService      `xml:"result>shared>service>entry"`
	SharedServiceGroups []panServiceGroup `xml:"result>shared>service-group>entry"`
	DAGs                []struct {
		Vsys    string `xml:"vsys"`
		Name    string `xml:"group-name"`
		Filter  string `xml:"filter"`
		Members []struct {
			Name string `xml:"name,attr"`
			Type string `xml:"type,attr"`
		} `xml:"member-list>entry"`
	} `xml:"result>dyn-addr-grp>entry"`
	Registered []struct {
		IP  string     `xml:"ip,attr"`
		Tag panMembers `xml:"tag"`
	} `xml:"result>entry"`
}

// sections each snapshot needs, by completeness flag.
var (
	objectSections     = []string{"tags", "address", "address-group", "service", "service-group", "shared"}
	membershipSections = []string{"dag-runtime", "registered-ip"}
)

// NormalisePAN builds the snapshot from one Palo Alto read. before and after
// are the config versions read around the sections. A changed version means
// the sections may mix two commits, so the snapshot is not complete.
func NormalisePAN(vsys, before, after string, sections, failed map[string]string) Snapshot {
	snap := Snapshot{
		Addresses: map[string]Address{}, Groups: map[string]AddressGroup{}, Services: map[string]Service{},
		ServiceGroups: map[string][]string{}, Tags: map[string]bool{}, Registered: map[string][]string{},
	}
	names := make([]string, 0, len(failed))
	for name := range failed {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		snap.Problems = append(snap.Problems, "READ_FAILED: "+name)
	}
	parsed := map[string]bool{}
	var all panObjects
	keys := make([]string, 0, len(sections))
	for name := range sections {
		keys = append(keys, name)
	}
	sort.Strings(keys)
	raw := sha256.New()
	for _, name := range keys {
		body := sections[name]
		fmt.Fprintf(raw, "%s\x00%s\x00", name, body)
		if _, bad := failed[name]; bad {
			continue
		}
		if strings.Contains(body, "No such node") {
			parsed[name] = true
			continue
		}
		var one panObjects
		if err := xml.Unmarshal([]byte(body), &one); err != nil {
			snap.Problems = append(snap.Problems, "MALFORMED: "+name)
			continue
		}
		if one.Status != "success" {
			snap.Problems = append(snap.Problems, "READ_FAILED: "+name)
			continue
		}
		parsed[name] = true
		merge(&all, one, name)
	}
	snap.SourceHash = hex.EncodeToString(raw.Sum(nil))
	have := func(list ...string) bool {
		for _, name := range list {
			if !parsed[name] {
				return false
			}
		}
		return true
	}
	snap.RulesComplete = have("rules")
	snap.ReferencedObjectsComplete = have(objectSections...)
	snap.MembershipReadComplete = have(membershipSections...)
	snap.EffectiveOrderComplete = snap.RulesComplete && before != "" && before == after
	if before != after {
		snap.Problems = append(snap.Problems, fmt.Sprintf("SOURCE_CHANGED_DURING_READ: config version %s then %s", before, after))
	}
	if before == after {
		snap.PolicyRevision = before
		snap.ObjectRevision = before
	}
	snap.Complete = snap.RulesComplete && snap.ReferencedObjectsComplete && snap.EffectiveOrderComplete && snap.MembershipReadComplete

	for _, t := range append(all.SharedTags, all.Tags...) {
		snap.Tags[t.Name] = true
	}
	for _, a := range append(all.SharedAddresses, all.Addresses...) {
		snap.Addresses[a.Name] = normaliseAddress(a)
	}
	for _, g := range append(all.SharedGroups, all.Groups...) {
		group := AddressGroup{Name: g.Name}
		if g.Dynamic != nil {
			group.Dynamic = true
			group.Filter = strings.TrimSpace(g.Dynamic.Filter)
		}
		if g.Static != nil {
			group.Static = g.Static.list()
		}
		snap.Groups[g.Name] = group
	}
	for _, d := range all.DAGs {
		if d.Vsys != "" && d.Vsys != vsys {
			continue
		}
		group, ok := snap.Groups[d.Name]
		if !ok {
			continue
		}
		for _, m := range d.Members {
			group.Members = append(group.Members, Member{Name: m.Name, Type: m.Type})
		}
		sort.Slice(group.Members, func(i, j int) bool { return group.Members[i].Name < group.Members[j].Name })
		snap.Groups[d.Name] = group
	}
	for _, s := range append(all.SharedServices, all.Services...) {
		snap.Services[s.Name] = normaliseService(s)
	}
	for _, g := range append(all.SharedServiceGroups, all.ServiceGroups...) {
		snap.ServiceGroups[g.Name] = g.Members.list()
	}
	for _, r := range all.Registered {
		tags := r.Tag.list()
		sort.Strings(tags)
		snap.Registered[r.IP] = tags
	}
	for i, r := range all.Rules {
		snap.Rules = append(snap.Rules, normaliseRule(r, i+1))
	}

	membership := map[string]any{"registered": snap.Registered}
	dyn := map[string][]Member{}
	for name, g := range snap.Groups {
		if g.Dynamic {
			dyn[name] = g.Members
		}
	}
	membership["groups"] = dyn
	snap.MembershipObservationID = shortHash(membership)
	snap.NormalisedHash = fullHash(map[string]any{
		"rules": snap.Rules, "addresses": snap.Addresses, "groups": snap.Groups, "services": snap.Services,
		"serviceGroups": snap.ServiceGroups, "tags": snap.Tags, "registered": snap.Registered,
	})
	return snap
}

func merge(all *panObjects, one panObjects, section string) {
	switch section {
	case "rules":
		all.Rules = one.Rules
	case "registered-ip":
		all.Registered = one.Registered
	default:
		all.Tags = append(all.Tags, one.Tags...)
		all.Addresses = append(all.Addresses, one.Addresses...)
		all.Groups = append(all.Groups, one.Groups...)
		all.Services = append(all.Services, one.Services...)
		all.ServiceGroups = append(all.ServiceGroups, one.ServiceGroups...)
		all.SharedTags = append(all.SharedTags, one.SharedTags...)
		all.SharedAddresses = append(all.SharedAddresses, one.SharedAddresses...)
		all.SharedGroups = append(all.SharedGroups, one.SharedGroups...)
		all.SharedServices = append(all.SharedServices, one.SharedServices...)
		all.SharedServiceGroups = append(all.SharedServiceGroups, one.SharedServiceGroups...)
		all.DAGs = append(all.DAGs, one.DAGs...)
	}
}

func normaliseAddress(a panAddress) Address {
	out := Address{Name: a.Name, Tags: a.Tag.list()}
	switch {
	case a.Netmask != "":
		out.Kind, out.Value = "ip-netmask", strings.TrimSpace(a.Netmask)
	case a.Range != "":
		out.Kind, out.Value = "ip-range", strings.TrimSpace(a.Range)
	case a.FQDN != "":
		out.Kind, out.Value = "fqdn", strings.TrimSpace(a.FQDN)
	case a.Wildcard != "":
		out.Kind, out.Value = "ip-wildcard", strings.TrimSpace(a.Wildcard)
	}
	return out
}

func normaliseService(s panService) Service {
	out := Service{Name: s.Name}
	for proto, ports := range map[string]*panPorts{"tcp": s.Protocol.TCP, "udp": s.Protocol.UDP, "sctp": s.Protocol.SCTP} {
		if ports != nil {
			out.Protocol = proto
			out.Ports = strings.TrimSpace(ports.Port)
			out.SourcePorts = strings.TrimSpace(ports.SourcePort)
		}
	}
	return out
}

// ruleFields are the rule elements the evaluator reads or knows to be
// informational. Any other element is an unknown dimension.
var ruleFields = map[string]bool{
	"from": true, "to": true, "source": true, "destination": true, "source-user": true, "category": true,
	"application": true, "service": true, "source-hip": true, "destination-hip": true, "tag": true,
	"action": true, "disabled": true, "negate-source": true, "negate-destination": true, "schedule": true,
	"rule-type": true, "profile-setting": true, "description": true, "log-start": true, "log-end": true,
	"log-setting": true, "group-tag": true,
}

func normaliseRule(r panRule, position int) Rule {
	out := Rule{
		ID: r.UUID, Name: r.Name, Position: position,
		From: r.From.list(), To: r.To.list(), Source: r.Source.list(), Destination: r.Destination.list(),
		SourceUser: r.SourceUser.list(), Category: r.Category.list(), Application: r.Application.list(),
		Service: r.Service.list(), SourceHIP: r.SourceHIP.list(), DestinationHIP: r.DestinationHIP.list(),
		Tags: r.Tag.list(), Action: strings.TrimSpace(r.Action),
		Disabled: yes(r.Disabled), NegateSource: yes(r.NegateSource), NegateDestination: yes(r.NegateDestination),
		Schedule: strings.TrimSpace(r.Schedule), RuleType: strings.TrimSpace(r.RuleType), Profiles: r.ProfileSetting != nil,
	}
	if out.ID == "" {
		out.ID = "name:" + r.Name
	}
	for _, e := range r.Other {
		if !ruleFields[e.XMLName.Local] {
			out.Extra = append(out.Extra, e.XMLName.Local)
		}
	}
	sort.Strings(out.Extra)
	return out
}

func yes(v string) bool {
	return strings.TrimSpace(v) == "yes"
}

func fullHash(v any) string {
	raw, _ := json.Marshal(v)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

func shortHash(v any) string {
	return fullHash(v)[:16]
}
