"""Firewall status is published by the collector report, not this script.

The UI reads update_cr. This script must not write a hardcoded Up, or it
replaces the collector result whenever the firewall changes.
"""


def process_state_cr(cr):
    return


process_cr = process_state_cr
