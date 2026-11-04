"""Firewall endpoint validation and interface attachment."""

from pathlib import Path

import pytest
import yaml

from firewall.intents.firewall.config_intent import process_cr as process_firewall
from firewall.intents.firewall.state_intent import process_state_cr as seed_firewall
from firewall.intents.firewall.translate import TranslateError
from firewall.intents.firewallinterface.config_intent import process_cr as process_interface
from firewall.intents.firewallinterface.state_intent import process_state_cr as seed_interface
from firewall.intents.firewallinterface.translate import translate_interface
from firewall.intents._runtime import eda

EXAMPLES = Path(__file__).resolve().parents[1] / "examples"


def _docs(name: str) -> list[dict]:
    text = (EXAMPLES / name).read_text(encoding="utf-8")
    return [doc for doc in yaml.safe_load_all(text) if doc]


def test_examples_are_external_endpoints():
    for name in ("01-palo-alto.yaml", "02-fortigate.yaml"):
        cr = _docs(name)[0]
        eda.emitted.clear()
        process_firewall(cr)
        assert eda.emitted == []
        assert cr["spec"]["endpointType"] == "external-endpoint"


def test_edge_interfaces_do_not_emit_fabric_objects():
    eda.emitted.clear()
    for cr in _docs("03-interfaces.yaml"):
        process_interface(cr)
    assert eda.emitted == []


def _nic(**spec):
    base = {"firewall": "palo-alto", "name": "ethernet1/3", "side": "inside", "address": "10.31.3.1/24"}
    base.update(spec)
    return {
        "apiVersion": "firewall.eda.labs/v1alpha1",
        "kind": "FirewallInterface",
        "metadata": {"name": "nic", "namespace": "clab-pan-d3l"},
        "spec": base,
    }


def test_add_interface_without_attachment_emits_nothing():
    assert translate_interface(_nic()) is None


def test_address_is_required():
    cr = _nic()
    del cr["spec"]["address"]
    with pytest.raises(TranslateError, match="address is required"):
        translate_interface(cr)


def test_attachment_and_advanced_are_exclusive():
    underlay = _docs("06-fortigate-2-underlay.yaml")[1]["spec"]["advanced"]
    cr = _nic(
        advanced=underlay,
        attachment={"node": "leaf1", "interface": "ethernet-1-4", "virtualNetwork": "pan-inside"},
    )
    with pytest.raises(TranslateError, match="not both"):
        translate_interface(cr)


def test_advanced_rejects_classic_bgp():
    underlay = _docs("06-fortigate-2-underlay.yaml")[1]["spec"]["advanced"]
    cr = _nic(advanced=underlay, bgp={"localAS": 65001, "peerAS": 65100})
    with pytest.raises(TranslateError, match="own BGP"):
        translate_interface(cr)


def test_vtep_address_is_an_advertised_ipv4_host():
    doc = _docs("06-fortigate-2-underlay.yaml")[0]
    doc["spec"]["advanced"]["vtepAddress"] = "10.252.0.2/32"
    translate_interface(doc)
    doc["spec"]["advanced"]["vtepAddress"] = "10.252.0.0/24"
    with pytest.raises(TranslateError, match="must be a /32"):
        translate_interface(doc)
    doc["spec"]["advanced"]["vtepAddress"] = "10.252.0.2/32"
    doc["spec"]["advanced"]["bgp"]["families"] = ["evpn"]
    with pytest.raises(TranslateError, match="ipv4-unicast family"):
        translate_interface(doc)


def _with_service(tenant="root"):
    doc = _docs("06-fortigate-2-underlay.yaml")[0]
    doc["spec"]["advanced"]["services"] = [{"tenant": tenant, "virtualNetwork": "fg2-local", "address": "10.200.0.1/24"}]
    return doc


def test_services_need_evpn_and_the_nic_tenant():
    doc = _with_service()
    translate_interface(doc)
    doc["spec"]["advanced"]["bgp"]["families"] = ["ipv4-unicast"]
    with pytest.raises(TranslateError, match="evpn address family"):
        translate_interface(doc)
    doc = _with_service("customer")
    with pytest.raises(TranslateError, match="NIC tenant"):
        translate_interface(doc)


def test_classic_bgp_is_ebgp():
    with pytest.raises(TranslateError):
        translate_interface(_nic(bgp={"mode": "ibgp", "localAS": 65001, "peerAS": 65001}))
    with pytest.raises(TranslateError, match="must differ"):
        translate_interface(_nic(bgp={"localAS": 65001, "peerAS": 65001}))
    assert translate_interface(_nic(bgp={"localAS": 65001, "peerAS": 65100})) is None


def test_peer_ip_is_another_host_in_the_nic_subnet():
    bgp = {"localAS": 65011, "peerAS": 65100, "peerIP": "10.31.11.1"}
    assert translate_interface(_nic(address="10.31.11.2/30", bgp=bgp)) is None
    bgp["peerIP"] = "10.31.11.2"
    with pytest.raises(TranslateError, match="firewall address"):
        translate_interface(_nic(address="10.31.11.2/30", bgp=bgp))
    bgp["peerIP"] = "10.31.12.1"
    with pytest.raises(TranslateError, match="not in 10.31.11.2/30"):
        translate_interface(_nic(address="10.31.11.2/30", bgp=bgp))


def test_bad_address_is_rejected():
    cr = {
        "apiVersion": "firewall.eda.labs/v1alpha1",
        "kind": "FirewallInterface",
        "metadata": {"name": "bad", "namespace": "clab-pan-d3l"},
        "spec": {
            "firewall": "palo-alto",
            "name": "ethernet1/3",
            "side": "inside",
            "address": "not-an-ip",
        },
    }
    with pytest.raises(TranslateError):
        translate_interface(cr)


def test_firewall_has_no_peering():
    for name in ("01-palo-alto.yaml", "02-fortigate.yaml"):
        assert "peering" not in _docs(name)[0]["spec"]


def test_bad_vendor_is_rejected():
    cr = {
        "apiVersion": "firewall.eda.labs/v1alpha1",
        "kind": "Firewall",
        "metadata": {"name": "other"},
        "spec": {"vendor": "checkpoint", "management": {"url": "https://192.0.2.1"}},
    }
    with pytest.raises(ValueError):
        process_firewall(cr)


def test_state_seed_does_not_clobber_collector():
    cr = _docs("01-palo-alto.yaml")[0]
    cr["status"] = {"operationalState": "Up", "health": 100}
    eda.emitted.clear()
    seed_firewall(cr)
    assert eda.emitted == []

    nic = _docs("03-interfaces.yaml")[0]
    eda.emitted.clear()
    seed_interface(nic)
    assert eda.emitted == []


def test_report_publishes_collector_status():
    from firewall.intents.firewallreport.state_intent import process_state_cr

    eda.emitted.clear()
    process_state_cr({
        "metadata": {"name": "palo-alto"},
        "spec": {
            "firewall": "palo-alto",
            "operationalState": "Degraded",
            "health": 70,
            "vendor": "paloalto",
            "reachable": True,
            "message": "API ok; 1 of 2 interfaces down",
            "interfaces": [
                {
                    "name": "palo-alto-inside",
                    "operationalState": "Down",
                    "observedAddress": "10.31.1.1/24",
                    "zone": "inside",
                }
            ],
        },
    })
    assert eda.emitted[0]["name"] == "palo-alto"
    assert eda.emitted[0]["status"]["operationalState"] == "Degraded"
    assert eda.emitted[0]["status"]["health"] == 70
    assert eda.emitted[1]["name"] == "palo-alto-inside"
    assert eda.emitted[1]["status"]["operationalState"] == "Down"
    assert "configState" not in eda.emitted[1]["status"]


def test_report_carries_the_config_state():
    from firewall.intents.firewallreport.state_intent import process_state_cr

    eda.emitted.clear()
    process_state_cr({
        "metadata": {"name": "palo-alto"},
        "spec": {
            "firewall": "palo-alto",
            "interfaces": [
                {
                    "name": "palo-alto-inside",
                    "operationalState": "Up",
                    "configState": "Committing",
                    "configDetail": "commit job 4300 ACT; not running on the firewall: BGP peer",
                    "commitJob": "4300",
                    "pendingSince": "2026-11-01T11:48:00Z",
                    "observedGeneration": 3,
                }
            ],
        },
    })
    status = eda.emitted[1]["status"]
    assert status["configState"] == "Committing"
    assert status["commitJob"] == "4300"
    assert status["observedGeneration"] == 3
    assert status["pendingSince"] == "2026-11-01T11:48:00Z"


def test_advanced_underlay_emits_default_bgp_and_policy():
    eda.emitted.clear()
    for cr in _docs("06-fortigate-2-underlay.yaml"):
        process_interface(cr)
    kinds = [item["schema"]["kind"] for item in eda.emitted]
    assert kinds == [
        "DefaultInterface",
        "Policy",
        "DefaultBGPGroup",
        "DefaultBGPPeer",
        "DefaultInterface",
        "Policy",
        "DefaultBGPGroup",
        "DefaultBGPPeer",
    ]
    assert not any(item["schema"]["kind"] == "Interface" for item in eda.emitted)
    peer = eda.emitted[3]
    assert peer["spec"]["interfaceKind"] == "DefaultInterface"
    assert peer["spec"]["peerIP"] == "10.23.0.1"
    assert peer["spec"]["localAS"]["autonomousSystem"] == 101
    assert peer["spec"]["peerAS"]["autonomousSystem"] == 65202
    assert peer["spec"]["l2VPNEVPN"]["enabled"] is True
    assert peer["spec"]["ipv4Unicast"]["enabled"] is True
    assert peer["spec"]["exportPolicies"] == ["fortigate-2-local-underlay"]
    assert peer["spec"]["importPolicies"] == ["fortigate-2-local-underlay"]
    assert eda.emitted[2]["spec"]["ipv4Unicast"]["enabled"] is True
    assert "services none" in eda.emitted[0]["spec"]["description"]
    assert eda.emitted[0]["spec"]["ipv4Addresses"][0]["ipPrefix"] == "10.23.0.254/24"
    assert eda.emitted[0]["spec"]["defaultRouter"] == "router-srl-spine-1"
    assert eda.emitted[0]["spec"]["interface"] == "srl-spine-1-ethernet-1-11"
    assert "vlanID" not in eda.emitted[0]["spec"]
    assert eda.emitted[1]["spec"]["statements"][0]["match"]["families"] == ["IPv4", "EVPN"]
    assert eda.emitted[4]["spec"]["defaultRouter"] == "router-srl-spine-2"
    assert "services none" in eda.emitted[4]["spec"]["description"]
    assert not any(item["schema"]["kind"] == "IRBInterface" for item in eda.emitted)
    assert not any(item["schema"]["kind"] == "BGPPeer" for item in eda.emitted)


def test_advanced_families_and_vlan_follow_the_spec():
    cr = _docs("06-fortigate-2-underlay.yaml")[1]
    cr["spec"]["advanced"]["bgp"]["families"] = ["evpn"]
    cr["spec"]["advanced"]["encapType"] = "dot1q"
    cr["spec"]["advanced"]["vlanID"] = 23
    eda.emitted.clear()
    process_interface(cr)
    interface, policy, group, peer = eda.emitted
    assert interface["spec"]["vlanID"] == 23
    assert interface["spec"]["subinterfaceIndex"] == 23
    assert policy["spec"]["statements"][0]["match"]["families"] == ["EVPN"]
    assert group["spec"]["ipv4Unicast"]["enabled"] is False
    assert peer["spec"]["l2VPNEVPN"]["enabled"] is True


def test_without_a_default_router_the_underlay_joins_the_one_named_after_the_node():
    cr = _docs("06-fortigate-2-underlay.yaml")[0]
    del cr["spec"]["advanced"]["defaultRouter"]
    eda.emitted.clear()
    process_interface(cr)
    assert eda.emitted[0]["spec"]["defaultRouter"] == "srl-spine-1"


def _inside_nic(mode, **route):
    route["mode"] = mode
    return _nic(
        name="ethernet1/1", address="10.31.11.2/30", configureFirewall=True,
        attachment={"node": "srl-leaf-1", "interface": "ethernet-1-30", "virtualNetwork": "fw-pan-inside"},
        bgp={"localAS": 65011, "peerAS": 65100},
        defaultRoute=route,
    )


class _VNet:
    def get_cr(self, **kwargs):
        return {"spec": {
            "irbInterfaces": [{"name": "gw", "spec": {"router": "fw-pan-inside-vrf",
                                                     "ipAddresses": [{"ipv4Address": {"ipPrefix": "10.31.1.1/24"}}]}}],
            "routedInterfaces": [{"name": "transit", "spec": {"router": "fw-pan-inside-vrf",
                                                             "ipv4Addresses": [{"ipPrefix": "10.31.11.1/30"}]}}],
        }}

    def update_cr(self, **kwargs):
        return kwargs


def _emit_with_vnet(cr):
    previous = eda.inner
    eda.inner = _VNet()
    eda.emitted.clear()
    try:
        process_interface(cr)
    finally:
        eda.inner = previous
    return eda.emitted


def test_fabric_static_default_is_a_static_route_on_the_attachment_leaf():
    emitted = _emit_with_vnet(_inside_nic("FabricStatic", bfd=True))
    assert len(emitted) == 1
    route = emitted[0]
    assert route["schema"] == {"group": "protocols.eda.nokia.com", "version": "v2", "kind": "StaticRoute"}
    assert route["name"] == "nic-default"
    assert route["spec"] == {
        "router": "fw-pan-inside-vrf", "nodes": ["srl-leaf-1"], "prefixes": ["0.0.0.0/0"],
        "nexthopGroup": {"nexthops": [{"ipPrefix": "10.31.11.2"}], "bfd": {"enabled": True}},
    }


def test_firewall_bgp_default_emits_nothing_on_the_fabric():
    assert _emit_with_vnet(_inside_nic("FirewallBGP", firewallNextHop="10.31.12.1")) == []


@pytest.mark.parametrize("change,message", [
    ({"side": "outside"}, "inside interface"),
    ({"configureFirewall": False}, "Configure Firewall"),
    ({"bgp": None}, "needs BGP"),
])
def test_firewall_bgp_default_needs_inside_bgp_and_configure(change, message):
    cr = _inside_nic("FirewallBGP")
    cr["spec"].update(change)
    with pytest.raises(TranslateError, match=message):
        translate_interface(cr)


def test_firewall_next_hop_must_not_point_back_at_the_fabric():
    with pytest.raises(TranslateError, match="points? back"):
        translate_interface(_inside_nic("FirewallBGP", firewallNextHop="10.31.11.1"))


def test_default_route_options_belong_to_their_mode():
    with pytest.raises(TranslateError, match="bfd is for FabricStatic"):
        translate_interface(_inside_nic("FirewallBGP", bfd=True))
    with pytest.raises(TranslateError, match="firewallNextHop is for FirewallBGP"):
        translate_interface(_inside_nic("FabricStatic", firewallNextHop="10.31.12.1"))


def test_service_vni_must_match_the_bridge_domain():
    class Bridge:
        def get_cr(self, **kwargs):
            if kwargs["schema"]["kind"] == "VirtualNetwork":
                return {"spec": {"bridgeDomains": [{"name": "fg2-local"}]}}
            return {"status": {"vni": 208}}

        def update_cr(self, **kwargs):
            return kwargs

    cr = _with_service()
    cr["spec"]["advanced"]["services"][0]["vni"] = 210
    previous = eda.inner
    eda.inner = Bridge()
    eda.emitted.clear()
    try:
        with pytest.raises(ValueError, match="service vni 210 does not match VNET fg2-local bridge domain fg2-local VNI 208"):
            process_interface(cr)
    finally:
        eda.inner = previous


def _derived_report(generation="Enabled"):
    return {"metadata": {"name": "palo-alto", "namespace": "clab-pan-d3l"}, "spec": {
        "firewall": "palo-alto", "compatibilityProfile": "microseg-1to1/1", "message": "",
        "generation": generation, "vendor": "paloalto", "exportMarker": "rule-tag",
        "rules": [{"position": 1, "name": "EDA-RED-to-BLUE-WEB", "translationState": "VALIDATED", "derivedEntries": 2},
                  {"position": 2, "name": "EDA-RED-to-SECURE", "translationState": "EVALUATED"}],
        "derived": {
            "profile": "microseg-1to1/1", "hash": "h1",
            "policy": {"name": "fw-palo-alto", "virtualNetworks": ["pan-inside", "pan-outside"], "entries": [
                {"rule": "EDA-RED-to-BLUE-WEB", "description": "palo-alto rule EDA-RED-to-BLUE-WEB", "sourceGroupTag": "eda-red",
                 "destinationGroupTag": "eda-blue", "protocol": "TCP", "destinationPortNumber": 80, "forward": "Accept",
                 "bidirectional": True},
                {"rule": "EDA-RED-to-BLUE-HIGH", "description": "palo-alto rule EDA-RED-to-BLUE-HIGH", "sourceGroupTag": "eda-red",
                 "destinationGroupTag": "eda-blue", "protocol": "UDP", "destinationPortRange": "8000-8100",
                 "sourcePortNumber": 53, "forward": "Drop"},
                {"rule": "EDA-BLUE-ANY", "description": "palo-alto rule EDA-BLUE-ANY", "sourceGroupTag": "eda-blue",
                 "destinationGroupTag": "eda-red", "forward": "Drop"}]},
        },
    }}


def test_generation_builds_the_policy_and_no_associations():
    from firewall.intents.firewallpolicyreport.config_intent import process_cr as derive

    eda.emitted.clear()
    derive(_derived_report())
    kinds = [(o["schema"]["group"], o["schema"]["kind"], o["name"]) for o in eda.emitted]
    assert kinds == [("microsegmentation.eda.nokia.com", "MicroSegmentationPolicy", "fw-palo-alto")]
    (out,) = eda.emitted
    assert out["ns"] == "clab-pan-d3l" and out["labels"] == {"firewall.eda.labs/firewall": "palo-alto"}
    policy = out["spec"]
    assert policy["serviceTargets"] == {"virtualNetworks": ["pan-inside", "pan-outside"]}
    web, high, anything = policy["entries"]
    assert web["match"] == {"sourceGroupTag": ["eda-red"], "destinationGroupTag": ["eda-blue"], "ipVersion": "IPv4",
                            "protocolName": "TCP", "destinationPortNumber": 80, "destinationPortOperator": "Equals"}
    assert web["action"] == {"forward": "Accept"} and web["bidirectional"] is True
    assert high["bidirectional"] is False and anything["bidirectional"] is False
    assert high["match"]["destinationPortRange"] == "8000-8100" and "destinationPortNumber" not in high["match"]
    assert high["match"]["sourcePortNumber"] == 53 and high["match"]["sourcePortOperator"] == "Equals"
    assert anything["match"] == {"sourceGroupTag": ["eda-blue"], "destinationGroupTag": ["eda-red"], "ipVersion": "IPv4"}
    assert anything["action"] == {"forward": "Drop"}


def test_a_report_without_a_translation_builds_nothing():
    from firewall.intents.firewallpolicyreport.config_intent import process_cr as derive

    eda.emitted.clear()
    derive({"spec": {"firewall": "x", "generation": "Enabled"}})
    no_firewall = _derived_report()
    del no_firewall["spec"]["firewall"]
    derive(no_firewall)
    derive(None)
    assert eda.emitted == []


def test_derive_needs_generation_enabled():
    from firewall.intents.firewallpolicyreport.config_intent import process_cr as derive

    eda.emitted.clear()
    for generation in ("Disabled", "Rejected", "Blocked", None):
        derive(_derived_report(generation=generation))
    assert eda.emitted == []


def test_derive_without_entries_emits_no_policy():
    from firewall.intents.firewallpolicyreport.config_intent import process_cr as derive

    report = _derived_report()
    report["spec"]["derived"]["policy"]["entries"] = []
    eda.emitted.clear()
    derive(report)
    assert eda.emitted == []


def _tagged_report(generation="Enabled"):
    report = _derived_report(generation=generation)
    report["spec"]["derived"]["groupTags"] = [{"name": "eda-red", "addressGroup": "eda-red"},
                                              {"name": "eda-secure", "addressGroup": "eda-secure"}]
    return report


def test_firewall_groups_become_group_tags_before_any_rule_translates():
    from firewall.intents.firewallpolicyreport.config_intent import process_cr as derive

    report = _tagged_report()
    report["spec"]["derived"]["policy"]["entries"] = []
    eda.emitted.clear()
    derive(report)
    assert [(o["schema"]["kind"], o["name"]) for o in eda.emitted] == [("GroupTag", "eda-red"), ("GroupTag", "eda-secure")]
    red = eda.emitted[0]
    assert red["ns"] == "clab-pan-d3l" and red["labels"] == {"firewall.eda.labs/firewall": "palo-alto"}
    assert red["spec"] == {"scope": "Global", "description": "palo-alto address group eda-red"}

    eda.emitted.clear()
    derive(_tagged_report())
    assert [o["schema"]["kind"] for o in eda.emitted] == ["GroupTag", "GroupTag", "MicroSegmentationPolicy"]

    eda.emitted.clear()
    derive(_tagged_report(generation="Disabled"))
    assert eda.emitted == []


def test_a_rejected_translation_keeps_its_group_tags_only():
    from firewall.intents.firewallpolicyreport.config_intent import process_cr as derive

    report = _tagged_report(generation="Rejected")
    report["spec"]["derived"]["steering"] = [_steer_row()]
    eda.emitted.clear()
    derive(report)
    assert [(o["schema"]["kind"], o["name"]) for o in eda.emitted] == [("GroupTag", "eda-red"), ("GroupTag", "eda-secure")]


def test_committed_state_lands_on_the_report_itself():
    from firewall.intents.firewallpolicyreport.state_intent import process_state_cr as committed

    eda.emitted.clear()
    committed(_derived_report())
    (out,) = eda.emitted
    assert out["schema"]["kind"] == "FirewallPolicyReport" and out["name"] == "palo-alto"
    assert out["status"] == {"message": "", "generation": "Enabled", "derivedHash": "h1", "policy": "fw-palo-alto",
                             "groupTags": 0, "entries": 3, "translated": 1, "steered": 0}
    eda.emitted.clear()
    committed(_tagged_report())
    assert eda.emitted[0]["status"]["groupTags"] == 2
    eda.emitted.clear()
    committed(_tagged_report(generation="Disabled"))
    status = eda.emitted[0]["status"]
    assert status["policy"] == "" and status["groupTags"] == 0 and status["derivedHash"] == "h1"


class _Interfaces:
    """The IRBInterfaceState and RoutedInterfaceState specs the Services App writes."""

    def get_cr(self, **kwargs):
        kind, name = kwargs["schema"]["kind"], kwargs["name"]
        if kind == "IRBInterfaceState" and name == "pan-inside-gw":
            return {"spec": {"interfaces": [{"node": "srl-leaf-1", "nodeInterface": "irb0.7"}]}}
        if kind == "RoutedInterfaceState" and name == "pan-inside-host2":
            return {"spec": {"subinterfaces": [{"node": "srl-leaf-1", "nodeInterface": "ethernet-1/32",
                                                "nodeSubinterface": "ethernet-1/32.4097", "subinterfaceIndex": 4097}]}}
        return None

    def update_cr(self, **kwargs):
        return kwargs


def _steer_row(state="STEERED", **change):
    row = {"rule": "EDA-WATCH-RED-HOST2", "state": state, "router": "pan-inside-vrf", "nextHop": "10.31.11.2",
           "hopNode": "srl-leaf-1",
           "source": {"prefix": "10.31.1.0/24", "virtualNetwork": "pan-inside", "gateway": "irbinterface/pan-inside-gw"},
           "destination": {"prefix": "10.31.13.0/30", "virtualNetwork": "pan-inside",
                           "gateway": "routedinterface/pan-inside-host2"}}
    row.update(change)
    return row


def _steer(report):
    import json
    from firewall.intents.firewallpolicyreport.config_intent import process_cr as derive

    previous = eda.inner
    eda.inner = _Interfaces()
    eda.emitted.clear()
    try:
        derive(report)
    finally:
        eda.inner = previous
    out = [o for o in eda.emitted if o["schema"]["kind"] == "Configlet"]
    for o in out:
        for c in o["spec"]["configs"]:
            c["config"] = json.loads(c["config"])
    return out


def test_a_watch_rule_steers_both_directions_through_the_firewall():
    report = _derived_report()
    report["spec"]["derived"]["steering"] = [_steer_row()]
    (configlet,) = _steer(report)
    assert configlet["schema"]["group"] == "config.eda.nokia.com" and configlet["schema"]["version"] == "v1"
    assert configlet["name"] == "fw-steer-palo-alto-srl-leaf-1" and configlet["ns"] == "clab-pan-d3l"
    assert configlet["labels"] == {"firewall.eda.labs/firewall": "palo-alto"}
    spec = configlet["spec"]
    assert spec["endpoints"] == ["srl-leaf-1"] and spec["operatingSystem"] == "srl"
    static, pbf = spec["configs"]
    assert static["path"] == '.network-instance{.name=="pan-inside-vrf"}.static' and static["operation"] == "Create"
    assert static["config"] == {"next-hop": [{"index": 1, "ip-address": "10.31.11.2", "resolve": False}],
                                "next-hop-group": [{"name": "fw-steer-palo-alto", "next-hop": [{"index": 1}]}]}
    assert pbf["path"] == '.network-instance{.name=="pan-inside-vrf"}.policy-forwarding' and pbf["operation"] == "Create"
    assert pbf["config"]["interface"] == [
        {"subinterface": "ethernet-1/32.4097", "apply-forwarding-policy": "fw-steer-ethernet-1-32-4097"},
        {"subinterface": "irb0.7", "apply-forwarding-policy": "fw-steer-irb0-7"}]
    back, out = pbf["config"]["policy"]
    assert out["policy-id"] == "fw-steer-irb0-7" and out["type"] == "pbr-policy"
    assert out["rule"] == [{"sequence-id": 10, "action": {"next-hop-group": "fw-steer-palo-alto"},
                            "match": {"ipv4": {"source-ip": {"prefix": "10.31.1.0/24"},
                                               "destination-ip": {"prefix": "10.31.13.0/30"}}}}]
    assert back["rule"][0]["match"]["ipv4"] == {"source-ip": {"prefix": "10.31.13.0/30"},
                                                "destination-ip": {"prefix": "10.31.1.0/24"}}


def test_a_watched_ip_is_steered_alone_and_its_return_traffic_too():
    report = _derived_report()
    host = {"prefix": "10.31.1.10/32", "subnet": "10.31.1.0/24", "virtualNetwork": "pan-inside",
            "gateway": "irbinterface/pan-inside-gw"}
    report["spec"]["derived"]["steering"] = [_steer_row(rule="EDA-WATCH-HOST2", source=host),
                                             _steer_row(state="ARMED", rule="EDA-WATCH-OTHER")]
    (configlet,) = _steer(report)
    policy = configlet["spec"]["configs"][1]["config"]
    rules = {p["policy-id"]: p["rule"] for p in policy["policy"]}
    assert rules["fw-steer-irb0-7"][0]["match"]["ipv4"] == {
        "source-ip": {"prefix": "10.31.1.10/32"}, "destination-ip": {"prefix": "10.31.13.0/30"}}
    assert rules["fw-steer-ethernet-1-32-4097"][0]["match"]["ipv4"] == {
        "source-ip": {"prefix": "10.31.13.0/30"}, "destination-ip": {"prefix": "10.31.1.10/32"}}


def test_an_armed_rule_steers_nothing():
    report = _derived_report()
    report["spec"]["derived"]["steering"] = [_steer_row(state="ARMED")]
    assert _steer(report) == []


def test_steering_on_another_leaf_resolves_the_next_hop():
    report = _derived_report()
    report["spec"]["derived"]["steering"] = [_steer_row(hopNode="srl-leaf-2")]
    (configlet,) = _steer(report)
    assert configlet["spec"]["configs"][0]["config"]["next-hop"][0]["resolve"] is True


def test_refused_rows_and_disabled_generation_steer_nothing():
    report = _derived_report()
    report["spec"]["derived"]["steering"] = [_steer_row(state="REFUSED")]
    assert _steer(report) == []
    for generation in ("Disabled", "Rejected", "Blocked"):
        report = _derived_report(generation=generation)
        report["spec"]["derived"]["steering"] = [_steer_row()]
        assert _steer(report) == []


def test_steering_without_node_subinterface_fails_the_transaction():
    report = _derived_report()
    row = _steer_row()
    row["destination"]["gateway"] = "routedinterface/missing"
    report["spec"]["derived"]["steering"] = [row]
    with pytest.raises(ValueError, match="routedinterface/missing has no node subinterface"):
        _steer(report)


def test_committed_status_counts_steered_pairs():
    from firewall.intents.firewallpolicyreport.state_intent import process_state_cr as committed

    report = _derived_report()
    report["spec"]["derived"]["steering"] = [_steer_row(), _steer_row(state="REFUSED")]
    eda.emitted.clear()
    committed(report)
    assert eda.emitted[0]["status"]["steered"] == 1


def test_policy_report_without_a_name_is_ignored():
    from firewall.intents.firewallpolicyreport.state_intent import process_state_cr as committed

    eda.emitted.clear()
    committed({"spec": {"firewall": "palo-alto"}})
    assert eda.emitted == []

