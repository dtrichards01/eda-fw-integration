# Firewall prototype

This is a concept prototype, not a product. The feature set is limited and
covers two lab use cases on Talos EDA #2, namespace
`clab-srl-leaf-spine-dcgw` (the `clab-pan-d3l` lab was retired on
2026-11-01), plus firewall policy translated into fabric microsegmentation
and per-host inspection (hybrid WATCH).

A product needs the Push Pull Provider first, as the interface between EDA
and the firewall API; development work for the FW Integration App is
tracked for sometime in 2027. The
collector in this prototype (`fwstatus`) is a lab stand-in for that
interface.

Operational detail and the same topology diagram are also in
[README.md](README.md). The step-by-step demo is in [DEMO.md](DEMO.md), the
layered policy and hybrid WATCH demo in
[DEMO-HYBRID-WATCH.md](DEMO-HYBRID-WATCH.md), and the v1.8.8 rule-tag WATCH
runbook in [DEMO-WATCH-STEERING.md](DEMO-WATCH-STEERING.md).

## Use case 1 — General firewall

An external firewall attaches to edge interfaces. Palo Alto and FortiGate 1
are this shape.

The virtual network owns the fabric service: the edge port, the router, the
routed or IRB interface, and the eBGP peer. This app does not create that
virtual network and does not emit those objects. Build the virtual network
first. The Virtual Network field lists virtual networks that already exist.

The Firewall resource is identity and management only: vendor, fabric, API
URL, and credential Secret. Addresses, tenants, and BGP live on each
Firewall Interface. A Firewall with no Firewall Interface is monitoring only.

A classic Firewall Interface sets Attachment (leaf node, port, existing
virtual network, encapsulation, VLAN) and, optionally, BGP (Fabric AS and
Firewall AS, always eBGP). With Configure Firewall on, the collector writes
the address, VLAN, zone, ping, and the eBGP neighbor in the selected tenant.
With Configure Firewall off, the interface is observe only: the collector
reports port and BGP state and writes nothing. Tenant is the virtual system
or VDOM. Empty uses `vsys1` or `root`.

Fabric AS is the peer AS on the firewall. Firewall AS is the firewall local
AS. The app does not originate a default route. Deleting the Firewall
Interface removes the config the collector has recorded. The physical port
stays.

## Use case 2 — FortiGate as an EVPN VTEP on the spines

FortiGate 2 joins the overlay as a VTEP. It is cabled to the spines, not
to leaf edge ports, and client virtual networks stay on the leaves. The
model is: eBGP from each spine to the firewall with the `evpn` family, the
VNI owned by the EDA virtual network, and the firewall mapping that VNI to
a VDOM.

The VNI is not learned by the firewall. A VTEP joins only the EVPN
instances it is configured for, so something has to write the EVPN instance
and VXLAN interface onto the FortiGate. In the prototype that is the
collector. In a product it would be the Push Pull Provider.

A Firewall Interface with Advanced Networking has its own section: spine
node and port, encapsulation and VLAN, BGP (Fabric AS, Firewall AS, address
families), and services. Attachment and classic BGP stay empty. The intent
builds the spine default interface, a policy for the chosen address
families, the default BGP group, and the default BGP peer. It does not
build a default router or the spine interface. Families default to:

- `ipv4-unicast`, which carries the firewall link subnet so the leaves can
  reach the VTEP.
- `evpn`, which carries the overlay routes.

Each service is a tenant (the VDOM) and an existing client virtual network.
The collector reads that network's bridge domain for the VNI, EVI, and route
target EDA allocated. It writes the same values to the FortiGate in that
VDOM: an EVPN instance, a VXLAN interface `vxlan<vni>` sourced from the
link port, and the service gateway address on that interface. An expected
VNI on the service is optional and has to match the bridge domain.

The lab demo stays in VDOM `root`. `fg2-local` (VNI 200) and `fg2-remote`
(VNI 201) are two services over the same EVPN sessions, not extra BGP
sessions or a second VDOM.

The VTEP should be a loopback. With the `port2` link address as the VTEP,
the leaves reach it through whichever spine they prefer. VXLAN that
arrives on `port3` is dropped, because the VXLAN interfaces are bound to
`port2`. That is the lab state today. With a VTEP address set, the
collector creates loopback `eda-vtep` (`/32`) in the VDOM, sources the
VXLAN interfaces from it, and advertises the `/32` on both sessions instead
of the link subnet. The field is `advanced.vtepAddress` (v1.3.7). The
FortiGate 2 evaluation license refuses the loopback, so the lab does not
use it yet. The link address cannot replace it, because SR Linux does not
accept a route whose prefix contains its own next hop. Each spine accepts
only the other FortiGate link subnet, so VXLAN to `10.23.0.1` arrives on
`port3`, where FortiGate 2 drops it.

## Topology

From v1.8.2 the lab is `clab-srl-leaf-spine-dcgw` (Fabric `pod-1`), shared
with the DCI and tenancy projects but on firewall-only VNETs. The Palo Alto
joins `fw-pan-inside` on `srl-leaf-1` `e1-30` to `fw-pan-outside` on
`srl-leaf-4` `e1-30`. FortiGate 1 joins `fw-fg-inside` on `srl-leaf-3`
`e1-30` to `fw-fg-outside` on `srl-leaf-2` `e1-30`. Each link is a /30 with
eBGP. The Palo Alto inside has three subnets with the `fw-demo` hosts on
`srl-leaf-1` `e1-22` to `e1-25` (RED `10.31.1.10` and `.11`, BLUE
`10.31.3.10`, GREEN `10.31.4.10`); each other zone has one client on the
leaf's `e1-31` (`10.31.2.10`, `10.21.1.10`, `10.21.2.10`). FortiGate 2 peers IPv4 and EVPN
with `srl-spine-1` and `srl-spine-2` on `e1-11`, in the default routers
`router-srl-spine-1/2`. The `pan-d3l` lab below is destroyed and is kept as
history. The README has the full port map.

### Former topology: pan-d3l (retired 2026-11-01)

The firewalls are KVM virtual machines, not containerlab nodes:

| Host | Runs |
|------|------|
| `100.124.186.51` (k0r4) | Containerlab (SR Linux leaves, spines, clients) and the Palo Alto VM |
| `100.124.186.50` | FortiGate 1 and FortiGate 2 VMs |

Palo Alto cables are local Linux bridges on `.51`. Each FortiGate cable
crosses from `.51` to `.50` in a Linux VXLAN tunnel (IDs 10021 to 10024).
That tunnel only stands in for a patch cable. It is not an EDA virtual
network or an EVPN VNI.

```mermaid
flowchart LR
  subgraph spines [Spines]
    spine1
    spine2
  end
  subgraph leaves [Leaves]
    leaf1
    leaf2
  end
  spine1 ---|e1-1 / e1-1| leaf1
  spine2 ---|e1-1 / e1-2| leaf1
  spine1 ---|e1-2 / e1-1| leaf2
  spine2 ---|e1-2 / e1-2| leaf2
  client1 ---|eth1 / e1-3| leaf1
  client3 ---|eth1 / e1-6| leaf1
  client2 ---|eth1 / e1-3| leaf2
  client4 ---|eth1 / e1-6| leaf2
  leaf1 ---|e1-4 / ethernet1/1| palo[Palo Alto]
  leaf2 ---|e1-4 / ethernet1/2| palo
  leaf1 ---|e1-5 / port2| fg1[FortiGate 1]
  leaf2 ---|e1-5 / port3| fg1
  spine1 ---|e1-3 / port2| fg2[FortiGate 2]
  spine2 ---|e1-3 / port3| fg2
  client5 ---|eth1 / e1-7| leaf1
  client6 ---|eth1 / e1-7| leaf2
```

Use case 1 is Palo Alto on `.51` (`ethernet1/1`, `ethernet1/2`) and
FortiGate 1 on `.50` (`port2`, `port3` on the leaves). Use case 2 is
FortiGate 2 on `.50` (`port2`, `port3` on the spines, eBGP with
`ipv4-unicast` and `evpn`). Its clients are on leaf `e1-7` in `fg2-local`
and `fg2-remote`.

## Resources and intents

Six resources:

| Resource | Role |
|----------|------|
| Firewall | One external firewall. Vendor is `paloalto` or `fortinet`. Management is the API URL and the credential Secret. Status has the state, health, a health reason naming each interface that is not up, and the tenants read from the firewall. A Firewall alone is monitoring only. |
| Firewall Interface | One NIC. Classic sets Attachment and BGP. Advanced Networking sets the spine port, BGP, families, and services. Configure Firewall on writes to the firewall; off is observe only. Status `configState` says whether the firewall runs the spec (v1.4.0). Default Route (v1.8.6) on an inside interface: FabricStatic, a fabric StaticRoute 0.0.0.0/0 to the firewall, or FirewallBGP, the firewall advertising 0.0.0.0/0 to that peer only. FirewallBGP is blocked when the routing context carries management, which is every lab FortiGate interface (root is the management VDOM). |
| Firewall Report | What the collector last read and wrote. The UI does not read this object directly. |
| Firewall Inventory | One row per firewall port or tenant, written by the collector. The Firewall Interface name and Tenant dropdowns read it. |
| Firewall Policy Report | One per Firewall with Policy Report Enabled (v1.8.5), created and written only by the collector and read-only in the UI: the committed policy snapshot, each address group mapped to the GroupTag of exactly the same name (an upper-case name or a `/32` member rejects its rules, v1.8.3), the classification of every rule tagged `eda-export-to-gbp`, and the translation. With the Firewall's Policy Generation Enabled it derives a GroupTag for each address group the operator has no GroupTag for, and MicroSegmentationPolicy `fw-<firewall>` (v1.8.0). AssociationPolicies stay with the operator. A rule tagged `eda-watch` adds Steering rows: subnet or host pairs inside IRB or routed subnets on one router, sent through the firewall in both directions (v1.8.8). With a dynamic address group as the source, each IP registered with its tag is steered alone as a `/32` with no commit, the row is ARMED while the group is empty, and warnings flag a firewall rule order that would let watched traffic through (hybrid WATCH, v1.8.9). |

Every kind needs a `status` object in its OpenAPI schema, even one the UI
does not list. If one kind has none, EDA cannot generate the app OpenAPI
and the whole Firewalls category disappears from the UI.

Firewall and Firewall Interface status is in the EDA database, so EQL can
query it, for example
`.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall fields [ name, status.operationalState, status.health ]`.
More queries are in [README.md](README.md).

Six intents. The state scripts on Firewall and Firewall Interface do nothing, so they cannot overwrite the collector with a hardcoded Up.

| Intent | Role |
|--------|------|
| Firewall config | Checks the Firewall. It does not create a virtual network, router, or BGP peer. |
| Firewall state | No-op. Status comes from the report. |
| Firewall Interface config | Checks the interface. Classic emits nothing on the fabric, except the StaticRoute of a FabricStatic default route. Advanced Networking emits the spine default interface, address family policy, default BGP group, and default BGP peer, and checks each service's expected VNI against its bridge domain. |
| Firewall Interface state | No-op. Status comes from the report. |
| Firewall Report state | Copies the collector report onto the Firewall and each Firewall Interface, including the config state. That is what the Firewalls page reads. |
| Firewall Policy Report config | Emits the derived GroupTags, MicroSegmentationPolicy `fw-<firewall>` and the steering Configlets `fw-steer-<firewall>-<node>` when the report says generation Enabled; Rejected keeps only the GroupTags. Never AssociationPolicies. |
| Firewall Policy Report state | Writes the committed generation, hash, policy name and counts to the report's own status. |

## Collector and the two APIs

`fwstatus` runs as Deployment `eda-fwstatus` in `eda-system`. Installing the app does not start it. It polls every 30 seconds (`-interval` in `deploy/collector.yaml`). The State Engine cannot call the firewall.

Each poll, for each Firewall:

1. Read the vendor, the API URL, and the Secret (`username`, `password`).
2. Read the bridge domain of each Advanced Networking service for its VNI, EVI, and route target.
3. Split Firewall Interfaces into live and deleting.
4. Withdraw NICs recorded on a previous push and no longer live, and services a live NIC no longer lists. Remove the finalizer after that succeeds.
5. For live NICs with Configure Firewall on: push the NIC, the eBGP neighbor, and the VXLAN services. Configure Firewall off writes nothing.
6. Read health, interfaces, BGP state, ports, and tenants back from the API.
7. Compare that running state with each interface spec and set its config state (below).
8. Write a Firewall Report. The report state intent publishes that onto the UI.
9. Sync the Firewall Inventory rows (ports and tenants) for the dropdowns.
10. Read the firewall's security policy, map its address groups to GroupTags, classify and translate it, and write the Firewall Policy Report when it changed.

The Firewall `spec.vendor` selects the API. Tenant selects where the push goes. Empty tenant is Palo Alto `vsys1` or FortiGate `root`.

Palo Alto uses the XML API (`/api/`). The collector logs in with a key, sets candidate config, and commits. While a commit job waits in the Palo Alto queue, it writes nothing and tries again on the next poll; a commit takes about 3 minutes on the lab VM-50. A candidate left uncommitted by an earlier poll is committed on the next one. Untagged address is a layer3 IP entry on the physical port. A VLAN is a subinterface (`ethernet1/1.21`). Allow Ping creates profile `eda-ping` and attaches it. BGP uses the `default` virtual router: Firewall AS is `local-as`, Fabric AS is the peer AS, and the peer address is the fabric peer (`bgp.peerIP`, or the other host on a `/30` or `/31`, or `.254`). `vsys1` uses the device virtual-router path. Another vsys uses that vsys path. This lab only has `vsys1`.

FortiGate uses the REST API (`/api/v2`). The collector logs in and sends CMDB calls with `?vdom=` set to the tenant. A VLAN is a separate interface (`port2.21`) on the parent port. Allow Ping adds `ping` to `allowaccess`. BGP is a small update of AS and router-id, then a neighbor whose IP is the fabric gateway, whose remote AS is the Fabric AS, and whose interface is the port or VLAN interface. `activate` follows `ipv4-unicast` and `activate-evpn` follows `evpn`. Classic sessions are IPv4 only. An Advanced Networking service is `system/evpn` (EVI and route target), `system/vxlan` (`vxlan<vni>`, VNI, EVPN id, underlay port or loopback `eda-vtep` as source), and the address on that VXLAN interface. With `ipv4-unicast`, the VTEP `/32`, or the underlay subnet when there is no VTEP address, is a `router/bgp/network` entry. When the VXLAN source changes and FortiOS refuses the update, the collector deletes and recreates that VXLAN interface. The collector does not originate a default route on either vendor.

Tenants in Firewall status come from Palo Alto `vsys` entries and FortiGate `system/vdom`.

A delete removes only a NIC the collector has recorded, on the next poll. The physical port stays. Palo Alto drops the address, zone member, BGP peer, VLAN unit, and `eda-ping` when nothing else uses it. FortiGate removes the VXLAN interfaces and EVPN instances first, then the advertised subnet, the neighbor, and the VLAN interface, or clears the address on an untagged port. `port1` is never cleared.

## Apply confirmation

EDA marks a Firewall Interface transaction done when the EDA side is
rendered. That does not mean the firewall runs it: a Palo Alto commit takes
about 3 minutes and can fail. From v1.4.0 the collector reads the running
state back through the vendor API after each push and sets
`status.configState`:

| State | Meaning |
|-------|---------|
| NotManaged | Configure Firewall is off. Observe only. |
| Pending | Not running yet. `configDetail` lists what is missing, for example `address 10.31.11.2/30, zone inside`. |
| Committing | A Palo Alto commit job is queued or running, with its job ID. |
| Applied | Address, zone, BGP peer, and VXLAN services match the running state. |
| Verified | Applied, and the interface is Up (BGP Established when set). |
| Failed | The apply call failed, or the commit job finished with FAIL. The vendor detail is shown. |
| Removing | The interface is being deleted. |

The read-back is the running state, not the candidate: Palo Alto
`show interface all` and `show routing protocol bgp peer`, FortiGate
`system/interface` and the BGP neighbor monitor. The ping profile is not
part of the check. The collector records the job ID of each Palo Alto commit
it starts (annotation `firewall.eda.labs/last-commit`) and reads that job
while an interface is Pending. `pendingSince` restarts on each new
`metadata.generation`. A change that has not applied within 10 minutes says
`(not applied within 10m)`. This is status only; no EDA alarm is raised.

## Firewall policy to microsegmentation

Policy is defined on the firewall, learnt in EDA, and translated onto the
existing microsegmentation GroupTags. For each Firewall, in the vsys or VDOM
of `spec.policyScope` (default `vsys1` or `root`), each poll the collector reads,
read-only through the XML API: security rules, tags, addresses, address
groups, services and service groups (vsys and shared), the DAG runtime
membership, and registered IPs. It reads the config audit version before and
after, and reports `STALE_SOURCE` when it changed during the read. An
unreadable firewall keeps the last good result with health `UNAVAILABLE`.

Each rule gets the test plan v0.18 section 18 dimensions: classification
(`FABRIC_ENFORCEABLE`, `FABRIC_ENFORCEABLE_DENY`, `NGFW_REQUIRED`,
`UNSUPPORTED`), the candidate class, inspection requirement, translation
state, path state, and bypass authorisation, with reasons. A rule is
eligible only when it is enabled, carries the exact tag `eda-export-to-gbp`,
uses one address group on each side whose GroupTag (the group name in lower
case) exists and whose AssociationPolicies attach it where the firewall
members are, and has a complete context. App-ID, User-ID, URL and
security profiles make it `NGFW_REQUIRED`. Negation, schedules, unknown
fields, `any`, and ambiguous precedence make it `UNSUPPORTED`. The built-in
profile `microseg-1to1/1` translates the rest one-for-one.

Nothing is written to the firewall. GroupTags and AssociationPolicies are
only read. With Policy Generation Enabled, the one written object is
MicroSegmentationPolicy `fw-<firewall>`, a derived resource of the report.
The path from a discovered rule to an EDA microsegmentation policy, and
what each step still needs, is in [POLICY-GATES.md](POLICY-GATES.md).

## Limited feature set

- Palo Alto XML API and FortiGate REST API only. No CLI, SSH, or gNMI.
- No virtual network, VDOM, or virtual system is created. A second FortiGate
  VDOM and a second Palo Alto virtual system have to exist before a push.
- Firewall, Node, and Virtual Network are dropdowns. The node Interface
  lists that node's interfaces. After Firewall is chosen, the Firewall
  Interface name lists its physical ports and Tenant lists its virtual
  systems or VDOMs, from the collector's Firewall Inventory. A firewall the
  collector has not polled yet has empty lists.
- Allow Ping is off unless set, on both vendors. Palo Alto attaches
  management profile `eda-ping`. FortiGate adds `ping` to `allowaccess`.
  When it is off, ping does not work.
- Advanced Networking services are FortiGate only, and in the same VDOM as
  the underlay port.
- VLAN is optional. Empty leaves the port untagged.
- The collector removes a NIC only after it has recorded the push.
- Gateway addressing is `.254` in the NIC subnet (`.253` when the firewall
  itself is `.254`).
