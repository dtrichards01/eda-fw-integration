"""Validate a Firewall external endpoint."""

VENDORS = ("paloalto", "fortinet")
ENDPOINT_TYPE = "external-endpoint"


def _valid_management_url(url):
    if not isinstance(url, str):
        return False
    lower = url.lower()
    if lower.startswith("https://"):
        rest = url[8:]
    elif lower.startswith("http://"):
        rest = url[7:]
    else:
        return False
    host = rest.split("/")[0].split("@")[-1].split(":")[0]
    return bool(host)


class TranslateError(ValueError):
    """Invalid Firewall spec."""


def meta_spec(cr):
    meta = cr.get("metadata") or {}
    spec = cr.get("spec") or {}
    if not meta.get("name"):
        raise TranslateError("metadata.name is required")
    return meta, spec


def validate_firewall(cr):
    """Return the spec after checking vendor and management URL."""
    _, spec = meta_spec(cr)
    vendor = spec.get("vendor")
    if vendor not in VENDORS:
        raise TranslateError(f"vendor must be one of {list(VENDORS)}, got {vendor}")
    endpoint = spec.get("endpointType") or ENDPOINT_TYPE
    if endpoint != ENDPOINT_TYPE:
        raise TranslateError("endpointType must be external-endpoint")
    management = spec.get("management") or {}
    url = management.get("url") or ""
    if not _valid_management_url(url):
        raise TranslateError("management.url must be an http(s) URL with a host")
    return spec


def seed_firewall_status(cr):
    """Fill an empty status. Leave collector-written health in place."""
    status = cr.get("status") or {}
    if status.get("operationalState"):
        return None
    _, spec = meta_spec(cr)
    return {
        "endpointType": ENDPOINT_TYPE,
        "operationalState": "Unknown",
        "health": 0,
        "reachable": False,
        "vendor": spec.get("vendor"),
        "interfaceCount": 0,
        "message": "waiting for fwstatus collector",
    }
