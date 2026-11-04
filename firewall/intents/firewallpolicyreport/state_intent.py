"""Record on a policy report's own status what EDA committed.

The state intent runs only after the report's transaction commits, so the
collector reads status.generation and status.derivedHash to tell a refused
transaction from a slow one.
"""

try:
    import eda_common as eda
except ImportError:
    from firewall.intents._runtime import eda


def _schema(kind):
    return eda.Schema(group="firewall.eda.labs", version="v1alpha1", kind=kind)


def _committed_status(spec):
    derived = spec.get("derived") or {}
    policy = derived.get("policy") or {}
    entries = len(policy.get("entries") or [])
    generation = spec.get("generation") or ""
    translated = 0
    for r in spec.get("rules") or []:
        if r.get("derivedEntries"):
            translated += 1
    enabled = generation == "Enabled"
    built = enabled and entries > 0
    steered = 0
    if enabled:
        for row in derived.get("steering") or []:
            if row.get("state") == "STEERED":
                steered += 1
    return {
        "steered": steered,
        "message": spec.get("message") or "",
        "generation": generation,
        "derivedHash": derived.get("hash") or "",
        "policy": policy.get("name") if built else "",
        "groupTags": len(derived.get("groupTags") or []) if enabled else 0,
        "entries": entries,
        "translated": translated,
    }


def process_state_cr(cr):
    if not cr:
        return
    name = (cr.get("metadata") or {}).get("name")
    if not name:
        return
    eda.update_cr(schema=_schema("FirewallPolicyReport"), name=name, status=_committed_status(cr.get("spec") or {}))


process_cr = process_state_cr
