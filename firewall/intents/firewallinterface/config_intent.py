#!/usr/bin/env python3
"""Add a firewall NIC. Classic fabric objects stay on the virtual network.

Advanced Networking emits the spine underlay: default interface, address
family policy, default BGP group, and default BGP peer. A FabricStatic
default route emits one StaticRoute in the virtual network's router. Classic
BGP is pushed to the firewall, not built as a router or IRB.
"""

from firewall.intents._runtime import emit_cr
from firewall.intents.firewall.peering import fabric_default, nic_underlay
from firewall.intents.firewall.translate import TranslateError
from firewall.intents.firewallinterface.translate import translate_interface


def process_cr(cr: dict) -> None:
    if not cr:
        return
    try:
        translate_interface(cr)
        underlay = nic_underlay(cr) + fabric_default(cr)
    except TranslateError as exc:
        raise ValueError(str(exc)) from exc
    for resource in underlay:
        emit_cr(resource)
