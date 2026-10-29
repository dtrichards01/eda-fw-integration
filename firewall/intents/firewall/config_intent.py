#!/usr/bin/env python3
"""Process Firewall CR. The virtual network owns the edge router and BGP."""

from firewall.intents.firewall.translate import TranslateError, validate_firewall


def process_cr(cr: dict) -> None:
    if not cr:
        return
    try:
        validate_firewall(cr)
    except TranslateError as exc:
        raise ValueError(str(exc)) from exc
