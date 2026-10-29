# Changelog

## v1.3.13 (collector only)

- Collector: no heartbeat. A FirewallReport is written only when it changes, so an idle firewall creates no EDA transactions. `lastChecked` is the time of the last change, not the last poll. Collector liveness is the `eda-fwstatus` pod and its `polling firewalls` log line

## v1.3.12 (collector only)

- Collector: a new informational or debug event no longer writes the FirewallReport on its own. The firewalls log lines such as "DHCP statistics" and "Connection to Update server closed" every minute or two, so v1.3.11 still wrote a report about every 80 seconds. The events list is refreshed with the next other change or the 10-minute heartbeat. A new event at notice, warning, or above (FortiGate) or low and above (Palo Alto) is still written on the poll that sees it

## v1.3.11 (collector only)

- Collector: a FirewallReport is written only when it changes, or every 10 minutes so `lastChecked` still shows the collector is alive. Every report write is an EDA transaction, and v1.3.10 wrote all three lab reports every 30 seconds. Health, operational state, NIC state, BGP and message changes are still written on the poll that sees them
- Collector: events leave out the collector's own admin logins and logouts (FortiGate `action` login/logout, Palo Alto `auth-success` and "User ... logged in via") for the API user in the Firewall secret, and the FortiGate performance statistics row. They changed on every poll. Logins by other users are kept. Up to 50 log rows are read so five real events remain
- Collector: Palo Alto events show the log description (`opaque`) instead of the event ID, for example "Port ethernet1/2: Down" instead of `link-change`
- Collector: report interfaces are sorted by name. v1.3.10 listed them in random order

## v1.3.10

- Firewall Interface UI: Attachment and BGP are hidden while Advanced Networking is set, and Advanced Networking is hidden while either is set. Saving with both is refused. EDA can hide a field but not grey it out. The descriptions say that Advanced Networking creates the spine default interface, default BGP group and peer, and policy, and that Attachment and BGP need the virtual network created first
- Collector: no Palo Alto commit is queued while another commit waits. A commit takes about 3 minutes on the lab VM-50, and v1.3.9 queued one every poll, so 20 commits waited and the new addresses never reached the running config. A candidate left by an earlier failed commit is committed on the next poll, and a commit error carries the API detail
- Collector: when an interface address or fabric peer changes, the old Palo Alto address and the peer keyed by the old gateway, and the old FortiGate neighbor, are removed. v1.3.9 left the old `/24` on the Palo Alto port next to the new `/30`

## v1.3.9

- Firewall Interface `bgp.peerIP` (Fabric Peer IP). The fabric address the firewall peers with; it must be in the interface subnet and not the firewall address
- Without it, the collector derives the peer from the prefix: the other host on a `/30` or `/31`, and `.254` (or `.253`) in larger subnets. v1.3.8 always used `.254`, so a `/30` routed link pushed a neighbor that was not on the link

## Unreleased (lab only)

- `pan-d3l-vnets.yaml`: each firewall VNET router selects its own leaf through the TopoNode label `firewall-zone` (`inside` on leaf1, `outside` on leaf2) instead of `role=leaf`. The spare VRF and IRB on the other leaf were oper-down and held all four VNETs at Degraded. They are Up on one node each

## v1.3.8

- Collector: when the loopback VTEP cannot be created, that VDOM's VXLAN services are left untouched. v1.3.7 moved `vxlan200` and `vxlan201` onto the missing loopback, deleting them, when the FortiGate 2 evaluation license refused the loopback (CMDB -4, maximum number of entries)
- Example 06 no longer sets `vtepAddress`
- Docs: FortiGate 2 VXLAN root cause. SR Linux does not accept a route whose prefix contains its own next hop, so each spine accepts only the other FortiGate link subnet, and VXLAN reaches FortiGate 2 on `port3`. A loopback VTEP on a licensed FortiGate 2, or each spine advertising its own link subnet, fixes it. Palo Alto interfaces pushed and Up

## v1.3.7

- Firewall Interface `advanced.vtepAddress` (VTEP Address, IPv4 `/32`). This turns on the loopback VTEP the collector gained in v1.3.5
- Collector polls every 30 seconds instead of 60 (`-interval 30s` in `deploy/collector.yaml`)

## v1.3.6

- Docs only: FortiGate 1 untagged leaf cable, the FortiGate 2 loopback VTEP, the missing-status OpenAPI failure, and the Palo Alto interfaces recreated observe only. The collector is rebuilt from the same code under a new tag

## v1.3.5

- Firewall Inventory has a `status` object. Without it, EDA could not generate the app OpenAPI (`did not find status ... kind FirewallInventory`), `GET /openapi/v3/apps/firewall.eda.labs/v1alpha1` returned 500, and the Firewalls category vanished from the UI in v1.3.3
- Collector: an Advanced Networking interface with a VTEP address gets FortiGate loopback `eda-vtep` (`/32`, ping) in its VDOM. Its VXLAN services are sourced from that loopback, and the `/32` is advertised in BGP instead of the link subnet. Removing the VTEP deletes the loopback. The Firewall Interface field `advanced.vtepAddress` is not in the schema yet, so this is inactive
- Firewall Interface intent rejects a VTEP address that is not an IPv4 `/32`, or that is set without `ipv4-unicast`

## v1.3.4 (collector only)

- FortiGate interface zone is read from the `zone` field only. Role (`lan`) is not a zone, and comparing it against the spec zone marked interfaces Degraded

## v1.3.3

- Firewall status `healthReason`: each interface that is not up and its cause (for example `port2: BGP 10.21.0.254 Active`), or the API error. Shown as the Health Reason column
- Health shows its meaning from the States table (`80 · interface degraded`, `70 · interface down`, and so on). EDA has no list-cell tooltip
- BGP detail on an interface names the neighbor
- Topology docs: Palo Alto runs on `.51`, both FortiGates on `.50`. VXLAN 10021 to 10024 are host tunnels for the cables, not EVPN VNIs. FortiGate 2 section rewritten around eBGP `evpn` from the spines and the VNI owned by the EDA virtual network. EQL queries for firewall status

## v1.3.1 (collector v1.3.2)

- New kind Firewall Inventory: one row per firewall port or tenant, written by the collector. The Firewall Interface name, Tenant, and service Tenant autocomplete from it once Firewall is set
- Node Interface autocomplete uses an EQL `query` on `.namespace.node.srl.interface`. The previous `eql` template was sent to EDA unexpanded
- Intent runtime passes `eda.Schema` to `eda.update_cr`. Advanced Networking spine objects were not emitted before this
- FortiGate BGP session mode comes from the local and remote AS instead of always `ibgp`
- Collector v1.3.2: the report write no longer panics on integer service fields (VNI, EVI). v1.3.0 and v1.3.1 stopped after the first firewall once FortiGate 2 had services
- Collector needs `firewallinventories` get, list, create, delete

## v1.3.0

- Firewall is vendor, fabric, and management only. `spec.peering` is removed; BGP and tenants are on the Firewall Interface
- Firewall status lists tenants read from the firewall (Palo Alto vsys, FortiGate VDOM)
- Firewall Interface: Firewall is a dropdown, Address is required, Allow Ping covers both vendors
- Configure Firewall off is observe only. The collector no longer pushes BGP for those interfaces
- Classic BGP is eBGP only. Advanced Networking has its own spine node, interface, encapsulation, VLAN, BGP, and address families (`ipv4-unicast`, `evpn`)
- Advanced Networking services: tenant plus client virtual network. The collector reads VNI, EVI, and route target from the bridge domain and pushes the FortiGate EVPN instance, VXLAN interface, and address. A service removed from the list is withdrawn
- With `ipv4-unicast`, the FortiGate advertises the underlay subnet so the leaves reach its VTEP
- Collector needs read access to `bridgedomains.services.eda.nokia.com`

## v1.2.10

- Summary explains each resource and intent, and how the collector uses the Palo Alto XML API and the FortiGate REST API

## v1.2.9

- Summary in `firewall/docs/SUMMARY.md`: concept prototype, two use cases, and the production path (Push Pull Provider in EDA 26.12.1)

## v1.2.8

- Allow Ping is off unless set. Palo Alto attaches management profile `eda-ping` only when it is set, and removes that profile when it is off so the NIC does not answer ping

## v1.2.7

- Palo Alto writes the NIC address as a layer3 IP entry, so the BGP local AS and peer AS can commit
- Allow Ping says it creates management profile `eda-ping`. Fabric AS and Firewall AS name which number is written on the firewall
- Virtual Network lists virtual networks that already exist and does not create one

## v1.2.6

- `firewall/docs/README.md` is the lab writeup and now includes the topology diagram, the VLAN push, and the delete behavior

## v1.2.5

- Firewall Interface has a VLAN field on the main form. Palo Alto pushes it as a subinterface. FortiGate pushes it as a VLAN interface on that port. Empty stays untagged
- Deleting a Firewall Interface also removes the eda-ping management profile from Palo Alto when nothing else uses it

## v1.2.4

- BGP on a FirewallInterface is written to the firewall API. The firewall Vendor selects Palo Alto or FortiGate. Tenant selects the virtual system or VDOM, and empty uses vsys1 or root
- FortiGate eBGP is a neighbor in that VDOM. EVPN is set only when Advanced Networking is on. No default route is originated
- Deleting a FirewallInterface removes that NIC address, zone, and BGP neighbor from the firewall. The collector does this on its next poll

## v1.2.3

- Palo Alto and Fortinet-1 no longer emit a router, IRB, BGP peer, or edge interface. Those belong on the virtual network
- BGP on a FirewallInterface is the firewall-side request. Tenant selects the existing virtual system or VDOM for the API push. Empty uses vsys1 or root
- Advanced Networking still emits the default interface, EVPN policy, default BGP group, and default BGP peer. It does not emit the spine interface or a default router
- Collector image `fwstatus:v1.2.3`

## v1.2.2

- Firewall and FirewallInterface operational state includes BGP when the interface specifies it. A port that is up with that session down is Degraded
- The state column uses the EDA circle icon: Up, Degraded, Down, Unknown
- Advanced Networking on a FirewallInterface emits a default interface, an EVPN policy, a default BGP group, and a default BGP peer. It does not emit a default router and it does not put the spine port in the client virtual network
- The advanced VNI has to match that client virtual network. Edge and underlay sessions are eBGP
- Collector image `fwstatus:v1.2.2` computes that rollup. The app install does not start the collector

## Lab 2026-10-04

Not an app release. FortiGate 1 is the leaf PE/CE firewall: one VLAN and one eBGP session per VDOM. FortiGate 2 is the EVPN firewall: spine1 `e1-3` and spine2 `e1-3` are the underlay interlinks. Both boxes are `multi-vdom`. Only VDOM `root` exists. The live FortiGate 1 cables are still untagged iBGP, and the live FortiGate 2 cables are still the leaf `e1-7` / `e1-8` pair.

## v1.2.1

- FirewallReport declares status and the collector fields, so the Firewalls page loads
- v1.2.0 returned HTTP 500 for the app OpenAPI (`did not find status` on FirewallReport) and the page listed no firewalls

## v1.2.0

- The Bridge field is removed from Firewall Interfaces
- Node and Interface are pickers. The interface list follows the selected node
- Configure Firewall pushes that NIC through the Palo Alto or FortiGate API
- The collector writes a FirewallReport. That report's state script publishes Firewall and FirewallInterface status
- The Firewall and FirewallInterface state scripts no longer publish a hardcoded Up

## v1.1.0

- Each interface names a tenant: a FortiGate VDOM or a Palo Alto virtual system
- Route handoff is clients-use-firewall, firewall-originates-default, or fabric-static-to-firewall
- Advanced Networking holds Fortinet EVPN VXLAN and the VNI. Palo Alto leaves it empty
- A VLAN id is required when the leaf encapsulation is dot1q
- The default route stays off unless the handoff says the firewall originates it

## v1.0.2

- Fabric is a list of the fabrics in the namespace
- Palo Alto tenants use eBGP to a virtual network
- FortiGate joins the underlay with EVPN VXLAN. Each VDOM uses iBGP. The license allows two
- Poll writes health, BGP, and recent events onto the firewall status
- FortiGate VXLAN is the bridge domain. The leaf cable stays untagged

## v1.0.1

- Firewall interfaces commit even when the leaf attachment cannot be emitted
- List columns for the firewall and its NICs

## v1.0.0

- External firewall endpoints for Palo Alto and FortiGate
- Health, status, and interface changes use the vendor API
- Intents validate the CR directly. They do not import generated `pysrc` modules.
