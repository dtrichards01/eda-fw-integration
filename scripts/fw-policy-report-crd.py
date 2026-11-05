#!/usr/bin/env python3
"""Write the FirewallPolicyReport CRD and OpenAPI. The collector writes the spec; nobody authors it.
The schema matches policy.Report in firewall/internal/policy/model.go.

One annotated schema is written to the OpenAPI with its UI hints. The CRD gets
the same schema with only descriptions: Kubernetes refuses unknown x- keys, and
value lists stay out of the CRD so an unexpected value never fails a write."""
import copy
import json
import pathlib

import yaml

ROOT = pathlib.Path(__file__).resolve().parent.parent / "firewall"
S = {"type": "string"}
B = {"type": "boolean"}
I = {"type": "integer"}
STRINGS = {"type": "array", "items": S}


def obj(props, required=None):
    out = {"type": "object", "properties": props}
    if required:
        out["required"] = required
    return out


def arr(item):
    return {"type": "array", "items": item}


def f(schema, title, description, order=None, category=None, advanced=False, enum=None, render=None):
    out = copy.deepcopy(schema)
    out["description"] = description
    if enum:
        out["enum"] = enum
    x = {"ui-title": title}
    if order is not None:
        x["ui-order-priority"] = order
    if category:
        x["ui-category"] = category
    if advanced:
        x["ui-advanced"] = True
    if render:
        x["ui-render"] = [{"condition": 'field==="%s"' % value, "color": color, "icon": icon, "text": text}
                          for value, color, icon, text in render]
    out["x-eda-nokia-com"] = x
    return out


HEALTH = [("OK", "kpi_success", "CheckCircleLtr", "OK"),
          ("STALE_SOURCE", "kpi_warning", "AlarmCircle", "Stale"),
          ("UNAVAILABLE", "kpi_neutral", "RemoveCircle", "Unavailable")]
GENERATION = [("Enabled", "kpi_success", "CheckCircleLtr", "Enabled"),
              ("Disabled", "kpi_neutral", "ToggleOff", "Disabled"),
              ("Blocked", "kpi_warning", "KpiStatusWarning", "Blocked"),
              ("Rejected", "kpi_critical", "AlarmCircle", "Rejected")]

snapshot = obj({
    "policyRevision": f(S, "Firewall Config Version", "Firewall config version read before the rules.", 10),
    "objectRevision": f(S, "Object Revision", "Firewall config version read after the objects. It differs from the Firewall Config Version when a commit landed during the read, and the snapshot is then incomplete.", 20),
    "complete": f(B, "Complete", "Every part of the read succeeded and both revisions match.", 30),
    "rulesComplete": f(B, "Rules Complete", "The rulebase was read.", 40),
    "referencedObjectsComplete": f(B, "Objects Complete", "Every address, group and service the rules name was read.", 50),
    "effectiveOrderComplete": f(B, "Order Complete", "The rule order was read.", 60),
    "membershipReadComplete": f(B, "Membership Complete", "The runtime members of dynamic groups were read.", 70),
    "membershipObservationId": f(S, "Membership ID", "Hash of the dynamic group members. It changes when an IP is registered, even at the same config version.", 80),
    "sourceHash": f(S, "Source Hash", "Hash of the raw API responses, computed by the collector.", 90),
    "normalisedHash": f(S, "Normalised Hash", "Hash of the vendor-neutral model built from the read, computed by the collector.", 100),
    "problems": f(STRINGS, "Problems", "Why the read is incomplete.", 110),
})
summary = obj({
    "rules": f(I, "Rules", "Every rule in the vsys or VDOM, exported or not.", 10),
    "exported": f(I, "Exported", "Rules carrying the export tag. Only these are evaluated and listed.", 20),
    "eligible": f(I, "Eligible", "Exported rules that passed every check.", 30),
    "fabricEnforceable": f(I, "Fabric Allow", "Allow rules the fabric enforces.", 40),
    "fabricEnforceableDeny": f(I, "Fabric Deny", "Deny rules the fabric enforces.", 50),
    "ngfwRequired": f(I, "NGFW Required", "Rules that need firewall inspection (App-ID, User-ID, URL, HIP, profiles).", 60),
    "unsupported": f(I, "Unsupported", "Rules that cannot be translated. Each rule says why.", 70),
    "steered": f(I, "Steered", "Pairs of rules tagged eda-watch that can be sent through the firewall: subnet pairs, and each watched IP with its destination.", 80),
})
steer_side = obj({
    "prefix": f(S, "Prefix", "The whole IRB or routed subnet, or a host or range inside one (a watched IP is a /32).", 10),
    "subnet": f(S, "Fabric Subnet", "The IRB or routed subnet a host or range lies in. Empty when Prefix is the whole subnet.", 15),
    "virtualNetwork": f(S, "Virtual Network", "Virtual network of the subnet.", 20),
    "gateway": f(S, "Gateway", "The IRB or routed interface that routes it, irbinterface/<name> or routedinterface/<name>.", 30),
})
steer_entry = obj({
    "rule": f(S, "Rule", "Firewall rule tagged eda-watch.", 10),
    "state": f(S, "State", "STEERED: both directions go through the firewall when generation is Enabled. ARMED: the rule's dynamic group has no members yet; tag an IP on the firewall to steer it. REFUSED: see reasons.", 20,
               render=[("STEERED", "kpi_success", "CheckCircleLtr", "Steered"),
                       ("ARMED", "kpi_neutral", "RemoveCircle", "Armed"),
                       ("REFUSED", "kpi_warning", "KpiStatusWarning", "Refused")]),
    "source": f(steer_side, "Source", "Source subnet or host.", 30),
    "destination": f(steer_side, "Destination", "Destination subnet or host.", 40),
    "router": f(S, "Router", "The router (VRF) both sides are on.", 50),
    "nextHop": f(S, "Next Hop", "The firewall interface address on that router.", 60),
    "hopNode": f(S, "Next Hop Node", "Leaf the firewall interface is attached to.", 70),
    "reasons": f(STRINGS, "Reasons", "Why the pair is not steered, or why the rule is armed.", 80),
    "warnings": f(STRINGS, "Warnings", "Where the firewall would let steered traffic through that the fabric policy does not carry: WATCH_ALLOW_NOT_IN_FABRIC (an allow rule that is not exported), WATCH_FALLTHROUGH_ALLOW (the first rule matching all of the pair allows it), WATCH_NO_DENY (nothing denies the rest).", 85),
    "ruleId": f(S, "Rule ID", "Firewall rule UUID.", 90, advanced=True),
})
member = obj({
    "name": f(S, "Name", "Address object or registered IP.", 10),
    "type": f(S, "Type", "address-object or registered-ip.", 20),
    "address": f(S, "Address", "The prefix the member resolves to.", 30),
    "state": f(S, "State", "IN_SCOPE: equals an IRB or routed subnet whose attachments carry only this GroupTag. HOST_NOT_SUPPORTED: a /32. NOT_AN_ATTACHMENT_SUBNET, SPLIT_ACROSS_TAGS, OUTSIDE_TAG_TARGETS, UNMANAGED, AMBIGUOUS_SCOPE, UNRESOLVED.", 40,
               render=[("IN_SCOPE", "kpi_success", "CheckCircleLtr", "In scope")]),
    "virtualNetworks": f(STRINGS, "Virtual Networks", "Virtual networks whose subnet the member equals.", 50),
})
group = obj({
    "addressGroup": f(S, "Address Group", "The firewall address group.", 10),
    "groupTag": f(S, "GroupTag", "The GroupTag of exactly the same name.", 20),
    "state": f(S, "State", "RESOLVED: usable in rules. NOT_ATTACHED: usable in rules, but no AssociationPolicy attaches the GroupTag yet, so the policy matches nothing for it until the operator attaches it. UNRESOLVED: see reasons. NO_GROUPTAG: the name cannot be a GroupTag (upper case or invalid), so its rules are rejected. EMPTY_MEMBERSHIP.", 30,
               render=[("RESOLVED", "kpi_success", "CheckCircleLtr", "Resolved"),
                       ("NOT_ATTACHED", "kpi_neutral", "RemoveCircle", "Not attached"),
                       ("UNRESOLVED", "kpi_warning", "KpiStatusWarning", "Unresolved"),
                       ("NO_GROUPTAG", "kpi_critical", "AlarmCircle", "No GroupTag"),
                       ("EMPTY_MEMBERSHIP", "kpi_warning", "KpiStatusWarning", "Empty")]),
    "tagSource": f(S, "Tag Source", "Who makes the GroupTag: derived (this report), operator (an existing GroupTag), or firewall:<name> (another firewall). Empty when there is none.", 40),
    "dynamic": f(B, "Dynamic", "A dynamic group, whose members come from a tag filter.", 50),
    "filter": f(S, "Filter", "The dynamic group's tag filter.", 60),
    "virtualNetworks": f(STRINGS, "Virtual Networks", "Where the operator's AssociationPolicies attach the GroupTag; for NOT_ATTACHED, the virtual networks of its subnets.", 70),
    "members": f(arr(member), "Members", "Each member and its check.", 80),
    "reasons": f(STRINGS, "Reasons", "Why the group does not resolve.", 90),
})
rule = obj({
    "position": f(I, "Position", "Place in the rulebase.", 10),
    "name": f(S, "Name", "Firewall rule name.", 20),
    "classification": f(S, "Classification", "FABRIC_ENFORCEABLE, FABRIC_ENFORCEABLE_DENY, NGFW_REQUIRED or UNSUPPORTED.", 30,
                        render=[("FABRIC_ENFORCEABLE", "kpi_success", "CheckCircleLtr", "Fabric allow"),
                                ("FABRIC_ENFORCEABLE_DENY", "kpi_success", "CheckCircleLtr", "Fabric deny"),
                                ("NGFW_REQUIRED", "kpi_neutral", "RemoveCircle", "NGFW required"),
                                ("UNSUPPORTED", "kpi_neutral", "RemoveCircle", "Unsupported")]),
    "translationState": f(S, "Translation", "DISCOVERED (disabled rule), EVALUATED (checked, not translated), PROPOSED (passed every check), VALIDATED (translated into entries).", 40,
                          render=[("VALIDATED", "kpi_success", "CheckCircleLtr", "Validated")]),
    "derivedEntries": f(I, "Entries", "MicroSegmentationPolicy entries the rule produced.", 50),
    "reasons": f(STRINGS, "Reasons", "Why the rule is not translated.", 60),
    "action": f(S, "Action", "allow, deny or drop (Palo Alto); accept or deny (FortiGate).", 70),
    "source": f(STRINGS, "Source", "Source objects.", 80),
    "destination": f(STRINGS, "Destination", "Destination objects.", 90),
    "services": f(STRINGS, "Services", "Services resolved to protocol and ports.", 100),
    "applications": f(STRINGS, "Applications", "App-IDs. Anything but any needs the firewall.", 110),
    "from": f(STRINGS, "From Zones", "Firewall source zones. Informational, not translated.", 120),
    "to": f(STRINGS, "To Zones", "Firewall destination zones. Informational, not translated.", 130),
    "enabled": f(B, "Enabled", "The rule is enabled on the firewall.", 140),
    "eligible": f(B, "Eligible", "The rule passed every check.", 150),
    "candidate": f(S, "Candidate", "What the rule would be once identity or scope resolves. Empty when nothing on the EDA side can make it translate.", 160),
    "inspectionRequirement": f(S, "Inspection", "FABRIC, NGFW or UNSUPPORTED: where the rule can be enforced.", 170),
    "requires": f(STRINGS, "Requires", "Capabilities the rule needs, checked against the compatibility profile.", 180),
    "id": f(S, "Rule ID", "Firewall rule UUID.", 190, advanced=True),
    "pathRequirement": f(B, "Path Required", "Reserved: traffic must cross the firewall. Not managed yet.", 200, advanced=True),
    "pathState": f(S, "Path State", "Reserved for firewall path steering. Always NOT_MANAGED.", 210, advanced=True),
    "bypassAuthorisation": f(S, "Bypass", "Reserved for firewall bypass. Always NOT_AUTHORISED.", 220, advanced=True),
})
derived_entry = obj({
    "rule": f(S, "Rule", "Firewall rule the entry comes from.", 10),
    "sourceGroupTag": f(S, "Source GroupTag", "Source GroupTag.", 20),
    "destinationGroupTag": f(S, "Destination GroupTag", "Destination GroupTag.", 30),
    "protocol": f(S, "Protocol", "TCP or UDP. Empty matches every IPv4 protocol.", 40),
    "destinationPortNumber": f(I, "Destination Port", "Destination port.", 50),
    "destinationPortRange": f(S, "Destination Ports", "Destination port range.", 60),
    "sourcePortNumber": f(I, "Source Port", "Source port.", 70),
    "sourcePortRange": f(S, "Source Ports", "Source port range.", 80),
    "forward": f(S, "Forward", "Accept or Drop.", 90),
    "bidirectional": f(B, "Bidirectional", "Also matches return traffic. Set for Accept, as on a stateful firewall; never for Drop.", 100),
    "description": f(S, "Description", "Entry description.", 110),
    "ruleId": f(S, "Rule ID", "Firewall rule UUID.", 120, advanced=True),
})
derived = obj({
    "policy": f(obj({
        "name": f(S, "Name", "The one MicroSegmentationPolicy for this firewall, fw-<firewall>.", 10),
        "virtualNetworks": f(STRINGS, "Virtual Networks", "Where the policy is applied.", 20),
        "entries": f(arr(derived_entry), "Entries", "Policy entries in rule order.", 30),
    }), "Policy", "The MicroSegmentationPolicy built when generation is Enabled.", 10),
    "groupTags": f(arr(obj({"name": f(S, "Name", "GroupTag name.", 10), "addressGroup": f(S, "Address Group", "Firewall group it is made from.", 20)})),
                   "GroupTags", "GroupTags this report builds: every group a translated rule uses that has no operator GroupTag. A group only rejected rules use is shown under Groups and not built.", 20),
    "steering": f(arr(steer_entry), "Steering", "Policy-based routing through the firewall for rules tagged eda-watch: one row per source and destination subnet pair, both directions, whole subnets only, same router only. Built as one Configlet per leaf when generation is Enabled.", 25),
    "blockers": f(STRINGS, "Blockers", "Fabric prerequisites that are missing. With any, generation is Blocked.", 30),
    "hash": f(S, "Hash", "Hash of this translation, computed by the collector. Status Derived Hash takes the same value once EDA committed it.", 40),
    "profile": f(S, "Profile", "Compatibility profile used.", 50),
})
spec = obj({
    "firewall": f(S, "Firewall", "The Firewall this report belongs to. Set by the collector: one report per Firewall, of the same name.", 10, "Overview"),
    "sourceHealth": f(S, "Source Health", "OK: a complete, consistent read. STALE_SOURCE: the read failed or a commit landed during it; the last good translation is kept. UNAVAILABLE: no policy reader for this vendor yet.", 20, "Overview",
                      enum=[v for v, *_ in HEALTH], render=HEALTH),
    "generation": f(S, "Generation", "The result of the Firewall's Policy Generation switch, which is set on the Firewall. Enabled: the policy is built. Disabled: preview only. Blocked: a fabric prerequisite is missing. Rejected: EDA refused the transaction; retried after 15 minutes.", 30, "Overview",
                    enum=[v for v, *_ in GENERATION], render=GENERATION),
    "message": f(S, "Message", "Why the read or the generation is not OK.", 40, "Overview"),
    "reasons": f(STRINGS, "Reasons", "Report-wide reasons.", 50, "Overview"),
    "summary": f(summary, "Summary", "Rule counts.", 60, "Overview"),
    "virtualNetworks": f(STRINGS, "Virtual Networks", "Where the policy is applied: the virtual networks where the operator's AssociationPolicies attach the GroupTags the translation uses, and the virtual networks of the subnets of GroupTags not attached yet.", 70, "Overview"),
    "rules": f(arr(rule), "Rules", "Every exported rule in rulebase order, with its classification and reasons.", 100, "Policy"),
    "groups": f(arr(group), "Groups", "Every address group an exported rule names, mapped to its GroupTag.", 110, "Policy"),
    "derived": f(derived, "Derived", "The translation: the GroupTags and the MicroSegmentationPolicy.", 120, "Policy"),
    "vendor": f(S, "Vendor", "From the Firewall.", 200, "Source", enum=["paloalto", "fortinet"]),
    "managementMode": f(S, "Management Mode", "The vendor API the collector reads, never a CLI. Follows the vendor.", 210, "Source",
                        enum=["pan-os-xml-api-direct", "fortios-rest-api-direct"]),
    "managementScope": f(S, "Management Scope", "The vsys (Palo Alto) or VDOM (FortiGate) read, from the Firewall's Policy Scope. Default vsys1 or root.", 220, "Source"),
    "exportMarker": f(S, "Export Marker", "How a rule opts in: rule-tag (Palo Alto) or section-label (FortiGate).", 230, "Source",
                      enum=["rule-tag", "section-label"]),
    "exportTag": f(S, "Export Tag", "The marker value. Rules without it are counted, not evaluated.", 240, "Source"),
    "compatibilityProfile": f(S, "Compatibility Profile", "The rulebook for what translates one-for-one into a MicroSegmentationPolicy entry: IPv4, TCP or UDP ports, allow or deny, one group to one group. Versioned, so a report shows which rules it was judged by.", 250, "Source"),
    "lastSuccessfulRevision": f(S, "Last Good Revision", "Firewall config version of the last complete read.", 260, "Source"),
    "capturedAt": f(S, "Captured At", "When the collector read the firewall. A change to this alone writes nothing.", 270, "Source"),
    "correlationId": f(S, "Correlation ID", "Hash of the evaluator version, firewall, revision, membership and content. Changes when any of them do.", 300, advanced=True),
    "generationRejectedAt": f(S, "Rejected At", "When EDA last refused the policy.", 310, advanced=True),
    "snapshot": f(snapshot, "Snapshot", "What was read, with revisions and hashes.", 320, advanced=True),
}, required=["firewall"])
# The report state intent writes status after EDA commits the report, so the
# collector can tell a refused transaction from a slow one.
status = obj({
    "generation": f(S, "Generation", "What EDA committed.", 10, render=GENERATION),
    "policy": f(S, "Policy", "The MicroSegmentationPolicy built.", 20),
    "groupTags": f(I, "GroupTags", "Derived GroupTags built.", 30),
    "entries": f(I, "Entries", "Policy entries built.", 40),
    "translated": f(I, "Translated", "Rules translated.", 50),
    "steered": f(I, "Steered", "Pairs EDA sends through the firewall.", 55),
    "derivedHash": f(S, "Derived Hash", "The translation hash EDA committed. Equal to Derived Hash in the spec when the fabric holds this translation.", 60),
    "message": f(S, "Message", "Status message.", 70),
})


def crd_schema(node):
    if isinstance(node, dict):
        return {k: crd_schema(v) for k, v in node.items() if k not in ("x-eda-nokia-com", "enum", "readOnly", "title")}
    if isinstance(node, list):
        return [crd_schema(v) for v in node]
    return node


crd = {
    "apiVersion": "apiextensions.k8s.io/v1",
    "kind": "CustomResourceDefinition",
    "metadata": {"name": "firewallpolicyreports.firewall.eda.labs"},
    "spec": {
        "group": "firewall.eda.labs",
        "names": {"kind": "FirewallPolicyReport", "listKind": "FirewallPolicyReportList",
                  "plural": "firewallpolicyreports", "singular": "firewallpolicyreport"},
        "scope": "Namespaced",
        "versions": [{
            "name": "v1alpha1", "served": True, "storage": True,
            "schema": {"openAPIV3Schema": crd_schema(obj({"apiVersion": S, "kind": S, "metadata": {"type": "object"}, "spec": spec, "status": status}))},
            "subresources": {"status": {}},
        }],
    },
}
(ROOT / "crds" / "firewall.eda.labs_firewallpolicyreports.yaml").write_text(yaml.safe_dump(crd, sort_keys=False))

oas_spec = copy.deepcopy(spec)
oas_spec.update({"title": "Specification", "readOnly": True,
                 "x-eda-nokia-com": {"ui-order-priority": 10}})
oas_spec["description"] = ("A report, written by the firewall collector on every change; nothing here is created or edited. "
                           "One per Firewall with Policy Report Enabled, deleted when it is Disabled or the Firewall is deleted: "
                           "the committed security policy, each address group mapped to the GroupTag of exactly the same name, and "
                           "the classification and translation of every rule tagged eda-export-to-gbp. Turn generation on or off "
                           "with Policy Generation on the Firewall. Where the GroupTags attach stays with the operator's "
                           "AssociationPolicies.")
oas_status = copy.deepcopy(status)
oas_status.update({"title": "Status", "readOnly": True, "x-eda-nokia-com": {"ui-order-priority": 20},
                   "description": "What EDA committed, written by the report state intent."})
oas = {
    "type": "object",
    "title": "Firewall Policy Report",
    "properties": {"apiVersion": S, "kind": S, "metadata": {"type": "object"}, "spec": oas_spec, "status": oas_status},
    # The UI list query fetches only these fields, and View opens the row by
    # .metadata.name, so it must be first.
    "x-eda-nokia-com": {"ui-default-columns": [".metadata.name", ".metadata.namespace", ".spec.firewall", ".spec.sourceHealth", ".spec.generation", ".spec.snapshot.policyRevision",
                                               ".spec.summary.exported", ".status.groupTags", ".status.translated", ".status.policy", ".status.steered"]},
}
(ROOT / "openapiv3" / "eda_oas_firewall.eda.labs_firewallpolicyreports.json").write_text(json.dumps(oas, indent=2) + "\n")
print("wrote FirewallPolicyReport CRD and OpenAPI")
