"""Turn the STEERED rows of a policy report into policy-based routing.

The collector decides what is steered: whole IRB or routed subnets, or hosts
inside them such as a watched IP, on one router, with the firewall interface
on that router as next hop. This module finds the node subinterfaces of the
subnet each side lies in and writes one Configlet per node. Each subinterface
gets one forwarding policy that matches the side's prefix to the other side's
and sends it through the firewall, so a watched /32 is steered alone while the
rest of its subnet keeps the direct path. The firewall routes it back out of
the same interface, where no policy applies, so it is not steered twice.
"""

from firewall.intents._runtime import eda

CONFIGLET_API = "config.eda.nokia.com/v1"
LABEL = "firewall.eda.labs/firewall"
PRIORITY = 50


class SteerError(ValueError):
    """A STEERED row whose fabric side has no node subinterface."""


def _get(namespace, kind, name):
    try:
        cr = eda.get_cr(
            schema=eda.Schema(group="services.eda.nokia.com", version="v2", kind=kind),
            name=name,
            ns=namespace,
        )
    except Exception:
        return None
    if not isinstance(cr, dict):
        return None
    return cr


def _subinterfaces(namespace, gateway, router):
    """(node, subinterface, network instance) of an "irbinterface/<name>" or
    "routedinterface/<name>" gateway. The Services App writes them to the spec
    of the IRBInterfaceState or RoutedInterfaceState of the same name; a
    config intent cannot read the status of the IRBInterface itself."""
    kind, _, name = (gateway or "").partition("/")
    out = []
    spec = {}
    if kind == "irbinterface":
        spec = (_get(namespace, "IRBInterfaceState", name) or {}).get("spec") or {}
        rows = [(r.get("node"), r.get("nodeInterface")) for r in spec.get("interfaces") or []]
    elif kind == "routedinterface":
        spec = (_get(namespace, "RoutedInterfaceState", name) or {}).get("spec") or {}
        rows = []
        for r in spec.get("subinterfaces") or []:
            subif = r.get("nodeSubinterface")
            if not subif and r.get("nodeInterface") and r.get("subinterfaceIndex") is not None:
                subif = "%s.%s" % (r["nodeInterface"], r["subinterfaceIndex"])
            rows.append((r.get("node"), subif))
    else:
        rows = []
    instance = spec.get("routerConfiguredName") or router
    for node, subif in rows:
        if node and subif:
            out.append((node, subif, instance))
    if not out:
        raise SteerError("steering: %s has no node subinterface yet" % gateway)
    return out


def _policy_id(subinterface):
    out = ""
    for ch in subinterface:
        out += ch if ch.isalpha() or ch.isdigit() else "-"
    return "fw-steer-" + out


def _node_plans(namespace, rows):
    """{node: {router: {"hop": (ip, resolve), "subifs": {subif: [(src, dst)]}}}}"""
    plans = {}
    for row in rows:
        for side, other in (("source", "destination"), ("destination", "source")):
            src = row[side]["prefix"]
            dst = row[other]["prefix"]
            for node, subif, instance in _subinterfaces(namespace, row[side]["gateway"], row["router"]):
                vrf = plans.setdefault(node, {}).setdefault(instance, {"subifs": {}})
                vrf["hop"] = (row["nextHop"], node != row.get("hopNode"))
                matches = vrf["subifs"].setdefault(subif, [])
                if (src, dst) not in matches:
                    matches.append((src, dst))
    return plans


def _configs(router, plan, group):
    ip, resolve = plan["hop"]
    path = '.network-instance{.name=="%s"}' % router
    static = {
        "next-hop": [{"index": 1, "ip-address": ip, "resolve": resolve}],
        "next-hop-group": [{"name": group, "next-hop": [{"index": 1}]}],
    }
    policies, interfaces = [], []
    for subif in sorted(plan["subifs"]):
        pid = _policy_id(subif)
        rules = []
        for i, (src, dst) in enumerate(plan["subifs"][subif]):
            rules.append({
                "sequence-id": 10 * (i + 1),
                "match": {"ipv4": {"source-ip": {"prefix": src}, "destination-ip": {"prefix": dst}}},
                "action": {"next-hop-group": group},
            })
        policies.append({"policy-id": pid, "type": "pbr-policy", "rule": rules})
        interfaces.append({"subinterface": subif, "apply-forwarding-policy": pid})
    return [
        {"path": path + ".static", "operation": "Create", "config": _json(static)},
        {"path": path + ".policy-forwarding", "operation": "Create",
         "config": _json({"policy": policies, "interface": interfaces})},
    ]


def _json(value):
    """JSON text without the json module, which the intent runner may lack."""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, str):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(value, (list, tuple)):
        return "[" + ", ".join(_json(v) for v in value) + "]"
    if isinstance(value, dict):
        return "{" + ", ".join(_json(k) + ": " + _json(v) for k, v in value.items()) + "}"
    if value is None:
        return "null"
    raise SteerError("steering: cannot encode %r" % (value,))


def steering_resources(cr, namespace, firewall):
    """One Configlet per node for the STEERED rows of a report."""
    rows = []
    for row in ((cr.get("spec") or {}).get("derived") or {}).get("steering") or []:
        if row.get("state") == "STEERED" and row.get("router") and row.get("nextHop"):
            rows.append(row)
    if not rows:
        return []
    group = "fw-steer-" + firewall
    out = []
    plans = _node_plans(namespace, rows)
    for node in sorted(plans):
        configs = []
        for router in sorted(plans[node]):
            configs.extend(_configs(router, plans[node][router], group))
        out.append({
            "apiVersion": CONFIGLET_API,
            "kind": "Configlet",
            "metadata": {"name": "fw-steer-%s-%s" % (firewall, node), "namespace": namespace, "labels": {LABEL: firewall}},
            "spec": {"endpoints": [node], "operatingSystem": "srl", "priority": PRIORITY, "configs": configs},
        })
    return out
