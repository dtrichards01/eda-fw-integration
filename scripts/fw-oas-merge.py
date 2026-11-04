#!/usr/bin/env python3
"""Add the UI hints edabuilder generate rejects to its OpenAPI output.

edabuilder 26.8.1 cannot parse an ui-render list or a query autocomplete in a
Go marker. Every operationalState gets the status icon, and a health next to
it gets the meaning of each value from the States table. Every interface field
next to a node field gets that node's interfaces. The Firewall Interface name
and tenant fields, and each service tenant, read the FirewallInventory rows
the collector writes for the selected firewall. Autocomplete returns one
scalar per row, so a list on the Firewall Report cannot feed it.
"""
import json
import sys

RENDER = [
    {"condition": "field===\"Up\"", "color": "kpi_success", "icon": "ArrowUpCircle", "text": "Up"},
    {"condition": "field===\"Degraded\"", "color": "kpi_major", "icon": "AlarmCircle", "text": "Degraded"},
    {"condition": "field===\"Down\"", "color": "kpi_critical", "icon": "ArrowDownCircle", "text": "Down"},
    {"condition": "field===\"Unknown\"", "color": "kpi_warning", "icon": "RemoveCircle", "text": "Unknown"},
]
HEALTH = [
    {"condition": "field===100", "color": "kpi_success", "icon": "ArrowUpCircle", "text": "100"},
    {"condition": "field===80", "color": "kpi_major", "icon": "AlarmCircle", "text": "80 · interface degraded"},
    {"condition": "field===70", "color": "kpi_major", "icon": "AlarmCircle", "text": "70 · interface down"},
    {"condition": "field===50", "color": "kpi_major", "icon": "AlarmCircle", "text": "50 · no API credentials"},
    {"condition": "field===40", "color": "kpi_major", "icon": "AlarmCircle", "text": "40 · API login failed"},
    {"condition": "field===0", "color": "kpi_critical", "icon": "ArrowDownCircle", "text": "0 · unreachable or unknown"},
]
SOURCE_HEALTH = [
    {"condition": "field===\"OK\"", "color": "kpi_success", "icon": "ArrowUpCircle", "text": "OK"},
    {"condition": "field===\"STALE_SOURCE\"", "color": "kpi_major", "icon": "AlarmCircle", "text": "Stale source"},
    {"condition": "field===\"UNAVAILABLE\"", "color": "kpi_critical", "icon": "ArrowDownCircle", "text": "Unavailable"},
]
CLASSIFICATION = [
    {"condition": "field===\"FABRIC_ENFORCEABLE\"", "color": "kpi_success", "icon": "ArrowUpCircle", "text": "Fabric enforceable"},
    {"condition": "field===\"FABRIC_ENFORCEABLE_DENY\"", "color": "kpi_success", "icon": "ArrowUpCircle", "text": "Fabric enforceable deny"},
    {"condition": "field===\"NGFW_REQUIRED\"", "color": "kpi_major", "icon": "AlarmCircle", "text": "NGFW required"},
    {"condition": "field===\"UNSUPPORTED\"", "color": "kpi_warning", "icon": "RemoveCircle", "text": "Unsupported"},
]
CONFIG_STATE = [
    {"condition": "field===\"Verified\"", "color": "kpi_success", "icon": "ArrowUpCircle", "text": "Verified"},
    {"condition": "field===\"Applied\"", "color": "kpi_success", "icon": "ArrowUpCircle", "text": "Applied"},
    {"condition": "field===\"Committing\"", "color": "kpi_warning", "icon": "RemoveCircle", "text": "Committing"},
    {"condition": "field===\"Pending\"", "color": "kpi_warning", "icon": "RemoveCircle", "text": "Pending"},
    {"condition": "field===\"Removing\"", "color": "kpi_warning", "icon": "RemoveCircle", "text": "Removing"},
    {"condition": "field===\"Failed\"", "color": "kpi_critical", "icon": "ArrowDownCircle", "text": "Failed"},
    {"condition": "field===\"NotManaged\"", "color": "kpi_warning", "icon": "RemoveCircle", "text": "Not managed"},
]
INVENTORY = ".namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallinventory"


def query(ref, table, field, where):
    """Autocomplete field from table once ref is set. where is a JS expression."""
    return {
        "condition": "isSet(\"%s\")" % ref,
        "type": "query",
        "table": table,
        "field": field,
        "where-expression": where,
    }


def inventory(ref, kind):
    where = "'spec.firewall = \"'+%s+'\" AND spec.type = \"%s\"'" % (ref, kind)
    return query(ref, INVENTORY, "spec.value", where)


NODE_INTERFACES = query("self.node", ".namespace.node.srl.interface", "name",
                        "'.namespace.node.name = \"'+self.node+'\"'")
REPORT_PORTS = inventory("self.firewall", "port")
REPORT_TENANTS = inventory("self.firewall", "tenant")
SERVICE_TENANTS = inventory("spec.firewall", "tenant")


def hints(prop):
    return prop.setdefault("x-eda-nokia-com", {})


def add_complete(prop, entry):
    completes = hints(prop).setdefault("ui-auto-completes", [])
    completes[:] = [c for c in completes if c.get("type") not in ("eql", "query")]
    completes.append(entry)


def walk(schema, in_interface=False):
    if not isinstance(schema, dict):
        return
    props = schema.get("properties")
    if isinstance(props, dict):
        if "operationalState" in props:
            hints(props["operationalState"])["ui-render"] = RENDER
            if "health" in props:
                hints(props["health"])["ui-render"] = HEALTH
        if "configState" in props:
            hints(props["configState"])["ui-render"] = CONFIG_STATE
        if "sourceHealth" in props:
            hints(props["sourceHealth"])["ui-render"] = SOURCE_HEALTH
        if "classification" in props and "candidate" in props:
            hints(props["classification"])["ui-render"] = CLASSIFICATION
        if "node" in props and "interface" in props:
            add_complete(props["interface"], NODE_INTERFACES)
        if "firewall" in props and "side" in props:
            in_interface = True
            add_complete(props["name"], REPORT_PORTS)
            add_complete(props["tenant"], REPORT_TENANTS)
        elif in_interface and "tenant" in props and "virtualNetwork" in props:
            add_complete(props["tenant"], SERVICE_TENANTS)
        for child in props.values():
            walk(child, in_interface)
    walk(schema.get("items"), in_interface)


def main(src, dst):
    with open(src) as handle:
        doc = json.load(handle)
    walk(doc)
    with open(dst, "w") as handle:
        json.dump(doc, handle, indent=2)
        handle.write("\n")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
