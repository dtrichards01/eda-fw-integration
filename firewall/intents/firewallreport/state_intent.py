"""Copy a collector report onto the Firewall and FirewallInterface the UI reads."""

try:
    import eda_common as eda
except ImportError:
    from firewall.intents._runtime import eda


def _schema(kind):
    return eda.Schema(group="firewall.eda.labs", version="v1alpha1", kind=kind)


def process_state_cr(cr):
    if not cr:
        return
    spec = cr.get("spec") or {}
    firewall = spec.get("firewall")
    if not firewall:
        return
    health = spec.get("health")
    if health is None:
        health = 0
    status = {
        "operationalState": spec.get("operationalState") or "Unknown",
        "health": health,
        "healthReason": spec.get("healthReason") or "",
        "vendor": spec.get("vendor"),
        "version": spec.get("version"),
        "serial": spec.get("serial"),
        "model": spec.get("model"),
        "license": spec.get("license"),
        "reachable": bool(spec.get("reachable")),
        "endpointType": spec.get("endpointType") or "external-endpoint",
        "message": spec.get("message") or "",
        "collection": spec.get("collection") or "poll",
        "lastChecked": spec.get("lastChecked"),
        "interfaceCount": spec.get("interfaceCount") or 0,
    }
    if spec.get("networking") is not None:
        status["networking"] = spec.get("networking")
    if spec.get("bgp") is not None:
        status["bgp"] = spec.get("bgp")
    if spec.get("events") is not None:
        status["events"] = spec.get("events")
    if spec.get("tenants") is not None:
        status["tenants"] = spec.get("tenants")
    eda.update_cr(schema=_schema("Firewall"), name=firewall, status=status)
    for nic in spec.get("interfaces") or []:
        name = nic.get("name")
        if not name:
            continue
        nic_status = {
            "operationalState": nic.get("operationalState") or "Unknown",
            "observedAddress": nic.get("observedAddress") or "",
            "zone": nic.get("zone") or "",
            "attachmentName": nic.get("attachmentName") or "",
            "virtualNetwork": nic.get("virtualNetwork") or "",
            "message": nic.get("message") or "",
        }
        if nic.get("services") is not None:
            nic_status["services"] = nic.get("services")
        for key in ("configState", "configDetail", "commitJob", "appliedAt", "pendingSince", "observedGeneration"):
            if nic.get(key) is not None:
                nic_status[key] = nic.get(key)
        eda.update_cr(schema=_schema("FirewallInterface"), name=name, status=nic_status)


process_cr = process_state_cr
