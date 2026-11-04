"""Validate a FirewallInterface.

Classic: the virtual network owns the edge port. Advanced Networking: the
NIC is a FortiGate underlay to a spine and carries VXLAN services.
"""

from firewall.intents.firewall.translate import TranslateError, meta_spec


def _valid_prefix(address):
    if not isinstance(address, str) or "/" not in address:
        return False
    ip, prefix = address.split("/", 1)
    if not prefix.isdigit():
        return False
    bits = int(prefix)
    parts = ip.split(".")
    if len(parts) == 4 and bits <= 32:
        for part in parts:
            if not part.isdigit() or int(part) > 255:
                return False
        return True
    if ":" in ip and bits <= 128:
        return True
    return False

SIDES = ("inside", "outside")
ENCAP_TYPES = ("Null", "dot1q")
FAMILIES = ("ipv4-unicast", "evpn")
DEFAULT_FAMILIES = ["ipv4-unicast", "evpn"]


def _require(spec, key):
    value = spec.get(key)
    if not isinstance(value, str) or not value.strip():
        raise TranslateError(f"{key} is required")
    return value.strip()


def leaf_interface_name(interface: str) -> str:
    """EDA leaf ports use dashes. The node list uses ethernet-1/4."""
    return interface.replace("/", "-")


def attachment_name(node: str, interface: str) -> str:
    return f"{node}-{leaf_interface_name(interface)}"


def _ipv4_prefix(value, field):
    if not _valid_prefix(value) or ":" in value:
        raise TranslateError("%s must be an IPv4 prefix, got %s" % (field, value))


def _encap(section, field):
    encap = section.get("encapType") or "Null"
    if encap not in ENCAP_TYPES:
        raise TranslateError(f"{field}.encapType must be one of {list(ENCAP_TYPES)}")
    if encap == "dot1q" and not section.get("vlanID"):
        raise TranslateError(f"{field} dot1q needs a VLAN id")


def _as_pair(bgp, field):
    local_as = bgp.get("localAS") or 0
    peer_as = bgp.get("peerAS") or 0
    if local_as < 1 or peer_as < 1:
        raise TranslateError(f"{field} needs Fabric AS and Firewall AS")
    if local_as == peer_as:
        raise TranslateError(f"{field} is eBGP; Fabric AS and Firewall AS must differ")


def validate_interface(cr):
    """Check the NIC spec. One of Attachment or Advanced Networking."""
    _, spec = meta_spec(cr)
    _require(spec, "firewall")
    name = _require(spec, "name")
    if any(ch.isspace() for ch in name):
        raise TranslateError("name must not contain spaces")
    side = spec.get("side")
    if side not in SIDES:
        raise TranslateError(f"side must be one of {list(SIDES)}, got {side}")
    _ipv4_prefix(_require(spec, "address"), "address")
    attachment = spec.get("attachment") or {}
    advanced = spec.get("advanced") or {}
    if attachment and advanced:
        raise TranslateError("set Attachment for classic or Advanced Networking, not both")
    if attachment:
        _require(attachment, "node")
        _require(attachment, "interface")
        _require(attachment, "virtualNetwork")
        _encap(attachment, "attachment")
    _validate_bgp(spec)
    _validate_advanced(spec)
    _validate_default_route(spec)
    return spec


DEFAULT_MODES = ("None", "FabricStatic", "FirewallBGP")


def default_mode(spec):
    return (spec.get("defaultRoute") or {}).get("mode") or "None"


def _validate_default_route(spec):
    route = spec.get("defaultRoute") or {}
    mode = default_mode(spec)
    if mode not in DEFAULT_MODES:
        raise TranslateError(f"defaultRoute.mode must be one of {list(DEFAULT_MODES)}, got {mode}")
    if route.get("bfd") and mode != "FabricStatic":
        raise TranslateError("defaultRoute.bfd is for FabricStatic")
    if route.get("firewallNextHop") and mode != "FirewallBGP":
        raise TranslateError("defaultRoute.firewallNextHop is for FirewallBGP")
    if mode == "None":
        return
    if spec.get("side") != "inside":
        raise TranslateError("a default route goes on an inside interface; on outside it would point the outside network back at the firewall")
    if spec.get("advanced") or not spec.get("attachment"):
        raise TranslateError("a default route needs a classic Attachment")
    if mode == "FirewallBGP":
        if not spec.get("bgp"):
            raise TranslateError("FirewallBGP needs BGP on this interface")
        if not spec.get("configureFirewall"):
            raise TranslateError("FirewallBGP writes the firewall; turn on Configure Firewall")
        hop = route.get("firewallNextHop") or ""
        if hop and _ipv4_int(hop) is None:
            raise TranslateError("defaultRoute.firewallNextHop must be an IPv4 address, got %s" % hop)
        if hop and _in_subnet(hop, spec.get("address") or ""):
            raise TranslateError("defaultRoute.firewallNextHop %s is in this interface's subnet, so the default would point back at the fabric it is advertised to" % hop)


def _in_subnet(ip, prefix):
    value = _ipv4_int(ip)
    if value is None or "/" not in prefix:
        return False
    host_ip, bits = prefix.split("/", 1)
    host = _ipv4_int(host_ip)
    if host is None or not bits.isdigit():
        return False
    mask = (0xFFFFFFFF << (32 - int(bits))) & 0xFFFFFFFF
    return value & mask == host & mask


def families(advanced):
    return (advanced.get("bgp") or {}).get("families") or DEFAULT_FAMILIES


def _validate_advanced(spec):
    advanced = spec.get("advanced") or {}
    if not advanced:
        return
    if (advanced.get("underlay") or "evpn-vxlan") != "evpn-vxlan":
        raise TranslateError("advanced networking underlay must be evpn-vxlan")
    if spec.get("bgp"):
        raise TranslateError("advanced networking has its own BGP; leave classic BGP empty")
    _require(advanced, "node")
    _require(advanced, "interface")
    _encap(advanced, "advanced")
    _as_pair(advanced.get("bgp") or {}, "advanced BGP")
    for family in families(advanced):
        if family not in FAMILIES:
            raise TranslateError(f"address family must be one of {list(FAMILIES)}, got {family}")
    vtep = advanced.get("vtepAddress") or ""
    if vtep:
        _ipv4_prefix(vtep, "advanced vtepAddress")
        if not vtep.endswith("/32"):
            raise TranslateError("advanced vtepAddress must be a /32, got %s" % vtep)
        if "ipv4-unicast" not in families(advanced):
            raise TranslateError("advanced vtepAddress needs the ipv4-unicast family to advertise it")
    services = advanced.get("services") or []
    if services and "evpn" not in families(advanced):
        raise TranslateError("services need the evpn address family")
    tenant = spec.get("tenant") or ""
    seen = set()
    for service in services:
        vnet = _require(service, "virtualNetwork")
        _ipv4_prefix(_require(service, "address"), "service %s address" % vnet)
        if (service.get("tenant") or "") != tenant:
            raise TranslateError(
                "service %s tenant must be the NIC tenant; the VXLAN source port is in that VDOM" % vnet
            )
        key = (vnet, service.get("bridgeDomain") or "")
        if key in seen:
            raise TranslateError("service %s is listed twice" % vnet)
        seen.add(key)


def _validate_bgp(spec):
    bgp = spec.get("bgp")
    if not bgp:
        return
    if (bgp.get("mode") or "ebgp") != "ebgp":
        raise TranslateError("bgp.mode must be ebgp")
    _as_pair(bgp, "bgp")
    peer_ip = bgp.get("peerIP") or ""
    if peer_ip:
        _validate_peer_ip(peer_ip, spec.get("address") or "")


def _ipv4_int(ip):
    parts = ip.split(".")
    if len(parts) != 4:
        return None
    value = 0
    for part in parts:
        if not part.isdigit() or int(part) > 255:
            return None
        value = value * 256 + int(part)
    return value


def _validate_peer_ip(peer_ip, address):
    peer = _ipv4_int(peer_ip)
    if peer is None:
        raise TranslateError("bgp.peerIP must be an IPv4 address, got %s" % peer_ip)
    host_ip, bits = address.split("/", 1)
    host = _ipv4_int(host_ip)
    mask = (0xFFFFFFFF << (32 - int(bits))) & 0xFFFFFFFF
    if peer == host:
        raise TranslateError("bgp.peerIP %s is the firewall address" % peer_ip)
    if peer & mask != host & mask:
        raise TranslateError("bgp.peerIP %s is not in %s" % (peer_ip, address))


def translate_interface(cr):
    """Validate the NIC. Edge and underlay ports are created with the fabric."""
    validate_interface(cr)
    return None


def seed_interface_status(cr):
    """Fill an empty interface status without overwriting a collector update."""
    status = cr.get("status") or {}
    if status.get("operationalState"):
        return None
    _, spec = meta_spec(cr)
    attachment = spec.get("attachment") or spec.get("advanced") or {}
    seeded = {
        "operationalState": "Unknown",
        "zone": spec.get("zone") or "",
        "message": "waiting for fwstatus collector",
    }
    if attachment.get("node") and attachment.get("interface"):
        seeded["attachmentName"] = attachment_name(
            attachment["node"], attachment["interface"]
        )
        seeded["virtualNetwork"] = attachment.get("virtualNetwork") or ""
    return seeded
