"""Turn the collector's translation into GroupTags and one MicroSegmentationPolicy.

The collector decides what is fabric enforceable and writes it to
spec.derived of the FirewallPolicyReport, one per Firewall. This module only
maps those rows onto Microsegmentation App resources: a GroupTag for each
firewall address group the operator has not already made, and the policy over
them. It never emits AssociationPolicies, and it adds nothing, widens nothing,
and reorders nothing.
"""

from firewall.intents.firewallpolicyreport.steer import steering_resources

API = "microsegmentation.eda.nokia.com/v1alpha1"
LABEL = "firewall.eda.labs/firewall"


def _entry(row):
    match = {
        "sourceGroupTag": [row["sourceGroupTag"]],
        "destinationGroupTag": [row["destinationGroupTag"]],
        "ipVersion": "IPv4",
    }
    if row.get("protocol"):
        match["protocolName"] = row["protocol"]
    if row.get("destinationPortNumber"):
        match["destinationPortNumber"] = row["destinationPortNumber"]
        match["destinationPortOperator"] = "Equals"
    if row.get("destinationPortRange"):
        match["destinationPortRange"] = row["destinationPortRange"]
    if row.get("sourcePortNumber"):
        match["sourcePortNumber"] = row["sourcePortNumber"]
        match["sourcePortOperator"] = "Equals"
    if row.get("sourcePortRange"):
        match["sourcePortRange"] = row["sourcePortRange"]
    return {
        "description": row.get("description") or "",
        "bidirectional": bool(row.get("bidirectional")),
        "match": match,
        "action": {"forward": row["forward"]},
    }


def _meta(name, namespace, firewall):
    return {"name": name, "namespace": namespace, "labels": {LABEL: firewall}}


def derived_resources(cr):
    """The GroupTags, policy and steering Configlets for one report, or []
    unless the collector set generation Enabled (the Firewall allows policy
    generation, nothing blocks it, and EDA has not refused this translation).
    Rejected keeps only the GroupTags. The policy needs at least one translated
    rule; the GroupTags do not, so the operator can associate them before any
    rule translates."""
    spec = (cr or {}).get("spec") or {}
    derived = spec.get("derived")
    firewall = spec.get("firewall")
    generation = spec.get("generation")
    if generation not in ("Enabled", "Rejected") or not derived or not firewall:
        return []
    namespace = ((cr.get("metadata") or {}).get("namespace")) or "eda"
    out = []
    for tag in derived.get("groupTags") or []:
        if not tag.get("name"):
            continue
        out.append({
            "apiVersion": API,
            "kind": "GroupTag",
            "metadata": _meta(tag["name"], namespace, firewall),
            "spec": {
                "scope": "Global",
                "description": firewall + " address group " + (tag.get("addressGroup") or tag["name"]),
            },
        })
    # A refused translation keeps its GroupTags: AssociationPolicies name
    # them, and without them the Rejected report could not commit either.
    if generation == "Rejected":
        return out
    policy = derived.get("policy") or {}
    entries = [_entry(row) for row in policy.get("entries") or []]
    if entries and policy.get("name"):
        out.append({
            "apiVersion": API,
            "kind": "MicroSegmentationPolicy",
            "metadata": _meta(policy["name"], namespace, firewall),
            "spec": {
                "serviceTargets": {"virtualNetworks": list(policy.get("virtualNetworks") or [])},
                "entries": entries,
            },
        })
    out.extend(steering_resources(cr, namespace, firewall))
    return out
