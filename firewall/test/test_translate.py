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


def test_services_need_evpn_and_the_nic_tenant():
    doc = _docs("06-fortigate-2-underlay.yaml")[0]
    doc["spec"]["advanced"]["bgp"]["families"] = ["ipv4-unicast"]
    with pytest.raises(TranslateError, match="evpn address family"):
        translate_interface(doc)
    doc = _docs("06-fortigate-2-underlay.yaml")[0]
    doc["spec"]["advanced"]["services"][0]["tenant"] = "customer"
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
    assert peer["spec"]["localAS"]["autonomousSystem"] == 102
    assert peer["spec"]["peerAS"]["autonomousSystem"] == 65202
    assert peer["spec"]["l2VPNEVPN"]["enabled"] is True
    assert peer["spec"]["ipv4Unicast"]["enabled"] is True
    assert peer["spec"]["exportPolicies"] == ["fortigate-2-local-underlay"]
    assert peer["spec"]["importPolicies"] == ["fortigate-2-local-underlay"]
    assert eda.emitted[2]["spec"]["ipv4Unicast"]["enabled"] is True
    assert "services fg2-local,fg2-remote" in eda.emitted[0]["spec"]["description"]
    assert eda.emitted[0]["spec"]["ipv4Addresses"][0]["ipPrefix"] == "10.23.0.254/24"
    assert eda.emitted[0]["spec"]["defaultRouter"] == "spine1"
    assert eda.emitted[0]["spec"]["interface"] == "spine1-ethernet-1-3"
    assert "vlanID" not in eda.emitted[0]["spec"]
    assert eda.emitted[1]["spec"]["statements"][0]["match"]["families"] == ["IPv4", "EVPN"]
    assert eda.emitted[4]["spec"]["defaultRouter"] == "spine2"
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


def test_service_vni_must_match_the_bridge_domain():
    class Bridge:
        def get_cr(self, **kwargs):
            if kwargs["schema"]["kind"] == "VirtualNetwork":
                return {"spec": {"bridgeDomains": [{"name": "fg2-local"}]}}
            return {"status": {"vni": 208}}

        def update_cr(self, **kwargs):
            return kwargs

    cr = _docs("06-fortigate-2-underlay.yaml")[0]
    cr["spec"]["advanced"]["services"][0]["vni"] = 210
    previous = eda.inner
    eda.inner = Bridge()
    eda.emitted.clear()
    try:
        with pytest.raises(ValueError, match="service vni 210 does not match VNET fg2-local bridge domain fg2-local VNI 208"):
            process_interface(cr)
    finally:
        eda.inner = previous

