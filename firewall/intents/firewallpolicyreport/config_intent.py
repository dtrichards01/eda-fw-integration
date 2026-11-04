#!/usr/bin/env python3
"""Emit the GroupTags, the MicroSegmentationPolicy and the steering Configlets
a policy report carries.

They are derived resources of the report: the Microsegmentation App and the
Configlets build them on the nodes, the UI shows them as derived, and the next
transaction removes them when the report no longer carries them. Generation
other than Enabled emits nothing.
"""

from firewall.intents._runtime import emit_cr
from firewall.intents.firewallpolicyreport.derive import derived_resources


def process_cr(cr: dict) -> None:
    for resource in derived_resources(cr):
        emit_cr(resource)
