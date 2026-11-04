"""Fabric objects for one firewall.

Palo Alto and FortiGate classic sessions are built on the virtual network.
This app does not emit that router, IRB, or BGP peer. Advanced Networking
on a FortiGate interface is the underlay: a default interface, default BGP
group, default BGP peer, and a policy for the chosen address families. Each
service VNI is its client bridge domain's VNI. The spine port is not an edge
port in those virtual networks.
"""

from firewall.intents._runtime import eda
from firewall.intents.firewall.translate import TranslateError, meta_spec
from firewall.intents.firewallinterface.translate import attachment_name, families

BGP_API = "protocols.eda.nokia.com/v2"
ROUTING_API = "routing.eda.nokia.com/v1"
POLICY_API = "routingpolicies.eda.nokia.com/v1"
MANAGED_BY = "firewall.eda.labs"


def _labels(firewall):
    return {
        "app.kubernetes.io/managed-by": MANAGED_BY,
        "firewall.eda.labs/firewall": firewall,
    }


def _resource(api, kind, name, namespace, firewall, spec):
    return {
        "apiVersion": api,
        "kind": kind,
        "metadata": {
            "name": name,
            "namespace": namespace,
            "labels": _labels(firewall),
        },
        "spec": spec,
    }


def gateway_prefix(address):
    """Fabric gateway in the NIC subnet. The firewall keeps its own address."""
    if not isinstance(address, str) or "/" not in address:
        return ""
    ip, prefix = address.split("/", 1)
    parts = ip.split(".")
    if len(parts) != 4 or not prefix.isdigit():
        return ""
    if int(parts[3]) == 254:
        parts[3] = "253"
    else:
        parts[3] = "254"
    return "%s.%s.%s.%s/%s" % (parts[0], parts[1], parts[2], parts[3], prefix)


def _host(prefix):
    return prefix.split("/", 1)[0]


POLICY_FAMILIES = {"ipv4-unicast": "IPv4", "evpn": "EVPN"}


def nic_underlay(cr):
    """Default interface, default BGP, and policy for an advanced NIC.

    The client virtual networks are not extended by putting this port in a
    bridge. Each service VNI is a client bridge domain VNI, and an expected
    VNI on the service has to match it.
    """
    meta, spec = meta_spec(cr)
    advanced = spec.get("advanced") or {}
    if not advanced:
        return []
    namespace = meta.get("namespace") or "eda"
    firewall = spec["firewall"]
    node = advanced["node"]
    bgp = advanced.get("bgp") or {}
    services = advanced.get("services") or []
    for service in services:
        _match_service_vni(namespace, service)
    name = meta["name"]
    gateway = gateway_prefix(spec.get("address") or "")
    if not gateway:
        raise TranslateError("advanced underlay needs an IPv4 prefix")
    local_as = bgp.get("localAS")
    peer_as = bgp.get("peerAS")
    wanted = families(advanced)
    policy = "%s-underlay" % name
    group = "%s-underlay" % name
    vnets = ",".join(service["virtualNetwork"] for service in services) or "none"
    description = "%s %s underlay services %s" % (firewall, spec.get("name") or name, vnets)
    interface = {
        "description": description,
        "defaultRouter": advanced.get("defaultRouter") or node,
        "interface": attachment_name(node, advanced["interface"]),
        "subinterfaceIndex": 0,
        "ipv4Addresses": [{"ipPrefix": gateway, "primary": True}],
    }
    if (advanced.get("encapType") or "Null") == "dot1q":
        interface["subinterfaceIndex"] = advanced["vlanID"]
        interface["vlanID"] = advanced["vlanID"]
    afi = {
        "ipv4Unicast": {"enabled": "ipv4-unicast" in wanted},
        "l2VPNEVPN": {"enabled": "evpn" in wanted},
    }
    group_spec = {
        "description": description,
        "localAS": {"autonomousSystem": local_as},
        "peerAS": {"autonomousSystem": peer_as},
    }
    group_spec.update(afi)
    peer_spec = {
        "description": description,
        "group": group,
        "interface": name,
        "interfaceKind": "DefaultInterface",
        "peerIP": _host(spec["address"]),
        "localAS": {"autonomousSystem": local_as},
        "peerAS": {"autonomousSystem": peer_as},
        "importPolicies": [policy],
        "exportPolicies": [policy],
    }
    peer_spec.update(afi)
    return [
        _resource(ROUTING_API, "DefaultInterface", name, namespace, firewall, interface),
        _resource(POLICY_API, "Policy", policy, namespace, firewall, _family_policy(name, wanted)),
        _resource(BGP_API, "DefaultBGPGroup", group, namespace, firewall, group_spec),
        _resource(BGP_API, "DefaultBGPPeer", name, namespace, firewall, peer_spec),
    ]


def fabric_default(cr):
    """StaticRoute 0.0.0.0/0 to the firewall for a FabricStatic interface.

    It sits in the router of the virtual network subnet that holds the
    firewall address, on the attachment leaf only. EVPN carries it to the
    other leaves of that router.
    """
    meta, spec = meta_spec(cr)
    route = spec.get("defaultRoute") or {}
    if (route.get("mode") or "None") != "FabricStatic":
        return []
    attachment = spec.get("attachment") or {}
    namespace = meta.get("namespace") or "eda"
    host = _host(spec["address"])
    router = _router_for(namespace, attachment.get("virtualNetwork") or "", host)
    nexthop = {"ipPrefix": host}
    group = {"nexthops": [nexthop]}
    if route.get("bfd"):
        group["bfd"] = {"enabled": True}
    static = {
        "router": router,
        "nodes": [attachment["node"]],
        "prefixes": ["0.0.0.0/0"],
        "nexthopGroup": group,
    }
    return [_resource(BGP_API, "StaticRoute", "%s-default" % meta["name"], namespace, spec["firewall"], static)]


def _router_for(namespace, vnet, host):
    cr = _get(namespace, "VirtualNetwork", vnet)
    if not cr:
        raise TranslateError("virtual network %s not found" % vnet)
    vspec = cr.get("spec") or {}
    for kind in ("routedInterfaces", "irbInterfaces"):
        for entry in vspec.get(kind) or []:
            ispec = entry.get("spec") or {}
            for prefix in _prefixes(ispec):
                if _contains(prefix, host):
                    if not ispec.get("router"):
                        raise TranslateError("%s %s has no router" % (kind, entry.get("name")))
                    return ispec["router"]
    raise TranslateError("no routed or IRB interface in %s holds the firewall address %s" % (vnet, host))


def _prefixes(ispec):
    out = []
    for row in ispec.get("ipv4Addresses") or []:
        if row.get("ipPrefix"):
            out.append(row["ipPrefix"])
    for row in ispec.get("ipAddresses") or []:
        v4 = row.get("ipv4Address") or {}
        if v4.get("ipPrefix"):
            out.append(v4["ipPrefix"])
    return out


def _ipv4(ip):
    parts = ip.split(".")
    if len(parts) != 4:
        return None
    value = 0
    for part in parts:
        if not part.isdigit() or int(part) > 255:
            return None
        value = value * 256 + int(part)
    return value


def _contains(prefix, host):
    if "/" not in prefix:
        return False
    net, bits = prefix.split("/", 1)
    a, b = _ipv4(net), _ipv4(host)
    if a is None or b is None or not bits.isdigit():
        return False
    mask = (0xFFFFFFFF << (32 - int(bits))) & 0xFFFFFFFF
    return a & mask == b & mask


def _family_policy(name, wanted):
    return {
        "defaultAction": {"policyResult": "Reject"},
        "statements": [
            {
                "name": "10",
                "match": {"families": [POLICY_FAMILIES[family] for family in wanted]},
                "action": {"policyResult": "Accept"},
            }
        ],
        "configuredName": "%s-underlay" % name,
    }


def _match_service_vni(namespace, service):
    """Reject an expected VNI that is not the client bridge domain VNI."""
    vni = service.get("vni") or 0
    if vni < 1:
        return
    vnet = service["virtualNetwork"]
    bridge = service.get("bridgeDomain") or _only_bridge_domain(namespace, vnet)
    allocated = _bridge_vni(namespace, bridge)
    if allocated in (None, "", 0):
        return
    if int(allocated) != int(vni):
        raise TranslateError(
            "service vni %s does not match VNET %s bridge domain %s VNI %s" % (vni, vnet, bridge, allocated)
        )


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


def _only_bridge_domain(namespace, vnet):
    cr = _get(namespace, "VirtualNetwork", vnet)
    if not cr:
        return vnet
    names = [bd.get("name") for bd in (cr.get("spec") or {}).get("bridgeDomains") or []]
    if len(names) == 1 and names[0]:
        return names[0]
    if len(names) > 1:
        raise TranslateError("VNET %s has more than one bridge domain; set Bridge Domain" % vnet)
    return vnet


def _bridge_vni(namespace, bridge):
    cr = _get(namespace, "BridgeDomain", bridge)
    if not cr:
        return None
    return (cr.get("status") or {}).get("vni")

