# Firewalls

This lab app is a concept prototype, not a product. The summary, the two use cases, and what a product would need are in [SUMMARY.md](SUMMARY.md). A product needs the Push Pull Provider first, as the interface between EDA and the firewall API; development work for the FW Integration App is tracked for sometime in 2027.

This file is the operational writeup for the lab `clab-srl-leaf-spine-dcgw`, including the topology diagram. The retired `pan-d3l` lab is kept below for reference.
The resource intents and the collector's Palo Alto and FortiGate API path are in [SUMMARY.md](SUMMARY.md).
Palo Alto and FortiGate are not TopoNodes. Each firewall is a `Firewall`
resource. Each NIC is a `FirewallInterface`.

The Firewall resource is vendor, fabric, and management only. A Firewall
on its own is monitoring only. The collector polls it and does not write
address, VLAN, zone, or BGP. With Configure Firewall on, a Firewall
Interface pushes that NIC, its eBGP neighbor, and any Advanced Networking
services. With it off, the interface is observe only. The Firewall Vendor
selects Palo Alto or FortiGate. Tenant selects the virtual system or VDOM.
Empty uses `vsys1` or `root`.

A classic interface sets Attachment and BGP. Palo Alto and Fortinet-1 fabric
objects, the edge port, the router, and the BGP peer, belong on the virtual
network. The app does not emit them, so create the virtual network first.
Advanced Networking on Fortinet-2 has its own spine port, BGP, address
families, and services. It emits the default interface, address family
policy, default BGP group, and default BGP peer. It does not emit a default
router or the spine interface. The two are exclusive. In the form,
Attachment and BGP are hidden while Advanced Networking is set, and Advanced
Networking is hidden while either is set. EDA can hide a field but cannot
grey it out.

VLAN on the Firewall Interface (`spec.vlanID`) is pushed to the firewall.
Empty leaves the port untagged. Palo Alto creates `ethernet1/1.<vlan>`.
FortiGate creates `port2.<vlan>` on that port. Allow Ping is off unless set,
on both vendors. Palo Alto attaches management profile `eda-ping`. FortiGate
adds `ping` to `allowaccess`. When Allow Ping is off, ping does not work.
Deleting the Firewall Interface removes
the pushed address, VLAN interface, zone, BGP neighbor, and `eda-ping` when
nothing else uses that profile. The collector can remove only a NIC it has
recorded. The physical port stays.

## Topology

From v1.8.2 (2026-11-01) the firewalls sit in the containerlab
`srl-leaf-spine-dcgw`, EDA namespace `clab-srl-leaf-spine-dcgw`, Fabric
`pod-1` (overlay AS 65401, spines AS 101). The DCI and tenancy projects share
that containerlab, but the firewall tests use their own VNETs and clients and
touch none of theirs. The `pan-d3l` lab is destroyed and its namespace
removed; the section after this one is kept as history.

| Firewall | Port | Fabric port | VNET (router) | Addresses | BGP |
|----------|------|-------------|---------------|-----------|-----|
| Palo Alto inside | `ethernet1/1` | `srl-leaf-1` `e1-30` | `fw-pan-inside` (`fw-pan-inside-vrf`) | `10.31.11.2/30` | VRF AS 65011, PAN AS 65100 |
| Palo Alto outside | `ethernet1/2` | `srl-leaf-4` `e1-30` | `fw-pan-outside` (`fw-pan-outside-vrf`) | `10.31.12.2/30` | VRF AS 65012 |
| FortiGate 1 inside | `port2` | `srl-leaf-3` `e1-30` | `fw-fg-inside` (`fw-fg-inside-vrf`) | `10.21.11.2/30` | VRF AS 65021, FG AS 65201 |
| FortiGate 1 outside | `port3` | `srl-leaf-2` `e1-30` | `fw-fg-outside` (`fw-fg-outside-vrf`) | `10.21.12.2/30` | VRF AS 65022 |
| FortiGate 2 local | `port2` | `srl-spine-1` `e1-11` | default router `router-srl-spine-1` | `10.23.0.1/24` | spine AS 101, FG AS 65202, IPv4 + EVPN |
| FortiGate 2 remote | `port3` | `srl-spine-2` `e1-11` | default router `router-srl-spine-2` | `10.24.0.1/24` | same |

The Palo Alto inside VNET `fw-pan-inside` has three subnets in one VRF on
`srl-leaf-1`, with the demo hosts of the containerlab lab `fw-demo`
(`fw-demo-hosts.clab.yml`, managed with `bash scripts/fw-demo-hosts.sh
deploy|status|destroy`). The other zones have one client each on the leaf's
`e1-31`. Gateways are `.1` on the subnet's IRB:

| Client | Leaf port | Address | Zone |
|--------|-----------|---------|------|
| `fw-demo-red-1`, `fw-demo-red-2` | `srl-leaf-1` `e1-22`, `e1-23` | `10.31.1.10/24`, `10.31.1.11/24` | Palo Alto inside, RED (VLAN `fw-pan-inside`) |
| `fw-demo-blue-1` | `srl-leaf-1` `e1-24` | `10.31.3.10/24` | Palo Alto inside, BLUE (VLAN `fw-pan-blue`) |
| `fw-demo-green-1` | `srl-leaf-1` `e1-25` | `10.31.4.10/24` | Palo Alto inside, GREEN (VLAN `fw-pan-green`) |
| `fw-client-pan-outside` | `srl-leaf-4` `e1-31` | `10.31.2.10/24` | Palo Alto outside |
| `fw-client-fg-inside` | `srl-leaf-3` `e1-31` | `10.21.1.10/24` | FortiGate 1 inside |
| `fw-client-fg-outside` | `srl-leaf-2` `e1-31` | `10.21.2.10/24` | FortiGate 1 outside |

Inside and outside VRFs share no routes, so the firewall is the only path
between them. In the `fw-demo` lab, `srl-leaf-1` is an external container:
deploying or destroying the lab only adds or removes the host cables. The
other clients are plain containers (`--network none`, label
`fw-test=client`) cabled with `containerlab tools veth`; a containerlab
redeploy does not recreate them. Every client's only route is `10.0.0.0/8`
via its gateway, and blue-1, green-1 and the outside client serve HTTP on
port 80. FortiGate 2 has no client services. Its underlay sessions are up.

The VNETs are in `dcgw-fw-vnets.yaml` and the Interfaces (`e1-30` firewall
links, `e1-31` client ports, spine `e1-11`) and policy `fw-zone-export` in
`dcgw-fw-links.yaml`, both at the repo root. On k0r4 the six host bridges
stay. Each holds a veth into the dcgw node (`be1-30-leaf-1` in
`br-pan-inside`, `be1-30-leaf-4` in `br-pan-outside`, `be1-30-leaf-3` in
`br-fg-data`, `be1-30-leaf-2` in `br-fg-outside`, `be1-11-spine-1` in
`br-fg2-inside`, `be1-11-spine-2` in `br-fg2-outside`). The FortiGate cables
still cross to `.50` in VXLAN 10021 to 10024. A FirewallInterface with
`advanced` set can name the spine's default router (`defaultRouter`,
v1.8.2). A Fabric names it `router-<node>`.

## Former topology: pan-d3l (retired 2026-11-01)

EDA is Talos #2, `https://100.124.186.55/`, namespace `clab-pan-d3l`. The
firewalls are KVM virtual machines, not containerlab nodes and not EDA
TopoNodes. They run on two hosts:

| Host | Runs | Firewall management |
|------|------|---------------------|
| `nokia@100.124.186.51` (k0r4) | Containerlab: the SR Linux leaves and spines and the clients. The Palo Alto VM (QEMU/KVM, started by `start-fw-vms.sh`). | Palo Alto `https://100.124.186.51:8444` |
| `ubuntu@100.124.186.50` | The two FortiGate VMs (KVM): FortiGate 1 and FortiGate 2. | FortiGate 1 `https://100.124.186.50:8443`, FortiGate 2 `https://100.124.186.50:8445` |

Cable source: `pan-d3l.clab.yml` plus the host bridges in `start-fw-vms.sh`.
Palo Alto is on the same host as the fabric, so its cables are local Linux
bridges (`br-pan-inside`, `br-pan-outside`) between the leaf port and the VM
tap. The FortiGates are on another host, so each FortiGate cable is a Linux
VXLAN tunnel between `.51` and `.50`, IDs 10021 to 10024. That tunnel is
only the lab's stand-in for a patch cable. It is not an EDA virtual network
and not an EVPN VNI, and the fabric does not see it.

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

Palo Alto runs on `.51`. FortiGate 1 and FortiGate 2 run on `.50`, and
their four cables cross hosts in host tunnels 10021 to 10024.

| Link | Fabric (host tunnel for the cable) | Firewall or client |
|------|--------|--------------------|
| ISL | leaf1 `e1-1` — spine1 `e1-1`, leaf1 `e1-2` — spine2 `e1-1`, leaf2 `e1-1` — spine1 `e1-2`, leaf2 `e1-2` — spine2 `e1-2` | underlay eBGP, pool `ipv4-pool` `12.0.0.0/8` /31 |
| Palo Alto inside | leaf1 `e1-4` | `ethernet1/1` `10.31.1.1/24`, pushed by the collector |
| Palo Alto outside | leaf2 `e1-4` | `ethernet1/2` `10.31.2.1/24`, pushed by the collector |
| client1 | leaf1 `e1-3` | `10.31.1.2/24`, gateway `10.31.1.1` |
| client2 | leaf2 `e1-3` | `10.31.2.2/24`, gateway `10.31.2.1` |
| FortiGate 1 inside | leaf1 `e1-5` (tunnel 10021) | `port2` `10.21.0.1/24` |
| FortiGate 1 outside | leaf2 `e1-5` (tunnel 10022) | `port3` `10.22.0.1/24` |
| client3 | leaf1 `e1-6` | `10.21.0.3/24`, gateway `10.21.0.1` |
| client4 | leaf2 `e1-6` | `10.22.0.2/24`, gateway `10.22.0.1` |
| FortiGate 2 spine link | spine1 `e1-3` (tunnel 10023) | `port2` `10.23.0.1/24`, spine `10.23.0.254` |
| FortiGate 2 spine link | spine2 `e1-3` (tunnel 10024) | `port3` `10.24.0.1/24`, spine `10.24.0.254` |
| FortiGate 2 clients | leaf1 and leaf2 `e1-7` | virtual networks `fg2-local` (VNI 200) and `fg2-remote` (VNI 201) |

| Endpoint | Role | Management |
|----------|------|------------|
| `palo-alto` | Leaf eBGP, one virtual system | `https://100.124.186.51:8444` |
| `fortigate` | Leaf PE/CE. One VLAN and one eBGP session per VDOM | `https://100.124.186.50:8443` |
| `fortigate-2` | EVPN VTEP, eBGP to both spines | `https://100.124.186.50:8445` |

`spec.fabric` is a dropdown of the fabrics in the namespace.

Each interface sets `spec.tenant`. Palo Alto uses a virtual system (`vsys1`).
FortiGate uses a VDOM. Firewall status lists the tenants the collector read.
Both FortiGates are in `multi-vdom` mode. The license on each allows two
VDOMs (`used` 1, `max` 2). Only `root` exists. Creating `service` returned
CMDB error -4, maximum number of entries, so VDOM 2 is not on the box yet.

Clients gateway to the firewall and no default route is advertised. The
fabric gateway on each network is `.254`.

The two FortiGates are not the same role.

FortiGate 1 is standard leaf connectivity. Each tenant is a VDOM. Each VDOM
gets its own VLAN (`spec.vlanID` on the Firewall Interface, and `dot1q` on the leaf) and its own eBGP PE/CE
session to the leaf. It does not join the fabric underlay and it does not
originate the EVPN VTEP. The cables are untagged in VDOM `root`:
`port2` `10.21.0.1/24` and `port3` `10.22.0.1/24`, BGP AS 65201 toward
`.254` remote AS 65001. The VLAN-per-VDOM cutover waits until VDOM 2 exists.

Until then everything on that cable is untagged. In `pan-d3l-vnets.yaml`,
`fg-inside` and `fg-outside` use VLAN `null`, and the EDA Interfaces
`leaf1-ethernet-1-5` and `leaf2-ethernet-1-5` are `encapType: Null`. A
`Dot1q` leaf interface rejects the untagged subinterface (`vlan tagging
true inconsistent with subinterface 4097`), and the virtual network
transaction fails on every retry. As of 2026-10-07 the `fg-inside` and
`fg-outside` bridge domains (VNI 204 and 203) are Up and both FortiGate 1
sessions are Established.

Each firewall zone lives on one leaf. Inside is leaf1 and outside is leaf2,
for both Palo Alto and FortiGate 1. Each zone has one client port and one
firewall port. The TopoNodes carry the zone as a label (`firewall-zone=inside`
on leaf1 and `firewall-zone=outside` on leaf2), and each VNET router selects
its zone with `firewall-zone=<zone>,fabric=pan-d3l`. Selecting `role=leaf`
built every VRF and gateway IRB on both leaves. The gateway IP is on one
leaf only, so the copy on the other leaf stayed oper-down and every VNET
reported Degraded. With the zone selectors (2026-10-15) all four VNETs are
Up on one node each.

The clients route to the other zone through the firewall interface, not the
leaf gateway: client1 sends `10.31.2.0/24` via Palo Alto `10.31.1.1`, and
client3 sends `10.22.0.0/24` via FortiGate 1 `10.21.0.1`. The firewall
policy is what allows or blocks client1 to client2 and client3 to client4.

FortiGate 2 is the EVPN firewall. It joins the overlay as a VTEP instead
of hanging off a leaf edge port. Each spine has one routed link to it:
spine1 `e1-3` to `port2` and spine2 `e1-3` to `port3`. On each link EDA
runs an eBGP session from the spine (AS 102) to the FortiGate (AS 65202)
with two address families:

- `ipv4-unicast` carries the FortiGate link subnets, so the leaves can
  reach its VTEP address.
- `evpn` carries the overlay routes for the client virtual networks.

The VNI belongs to EDA, not to the firewall. `fg2-local` and `fg2-remote`
are ordinary virtual networks on leaf `e1-7`. Their bridge domains were
given VNI 200 and 201, EVI 100 and 101, and route targets `target:1:100`
and `target:1:101`. The FortiGate does not build anything from the EVPN
routes it receives: a VTEP only joins an EVPN instance it is configured
for. The collector therefore reads the VNI, EVI, and route target from each
bridge domain and writes the matching FortiGate config in the VDOM named by
the service tenant: `system/evpn` with that EVI and route target,
`system/vxlan` (`vxlan200`, `vxlan201`), and the gateway address on each
VXLAN interface (`10.200.0.1/24`, `10.201.0.1/24`). With a Push Pull
Provider (not yet available), that write would become the push.

In `examples/06-fortigate-2-underlay.yaml`, `fortigate-2-local` (`port2`
to spine1) carries both services, and `fortigate-2-remote` (`port3` to
spine2) is the second eBGP session. Today the VTEP address is the `port2`
address (`10.23.0.1`). As of 2026-10-07 both spine sessions are Established,
and the FortiGate reports `vxlan200` and `vxlan201` up.

The FortiGate 2 lab clients are client5 `10.200.0.3/24` (gateway
`10.200.0.1`) and client6 `10.201.0.2/24` (gateway `10.201.0.1`), set in
`start-fw-vms.sh`. As of 2026-10-07 they cannot reach the gateways. EVPN
control plane is up: the leaves list FortiGate 2 (`10.23.0.1`) as the remote
VTEP for VNI 200 and 201. But both leaves route to `10.23.0.0/24` through
spine2, because FortiGate 2 advertises that subnet on both sessions. The
VXLAN packets therefore arrive on `port3`, while `vxlan200` and `vxlan201`
are bound to `port2`, and FortiGate 2 drops them.

The chosen fix is a loopback VTEP. With `advanced.vtepAddress` set
(for example `10.252.0.2/32` on `fortigate-2-local`), the collector
creates loopback `eda-vtep` in the VDOM, sources `vxlan200` and `vxlan201`
from it, and advertises the `/32` instead of `10.23.0.0/24`. The loopback
is reachable on either spine link, so it does not matter which spine the
leaves pick. The collector has this code since v1.3.5 and the field since
v1.3.7. On 2026-10-07 FortiGate 2 refused the loopback: `POST
system/interface` returned CMDB -4, `reached the maximum number of
entries`. FortiGate 2 runs the evaluation license (serial `FGVMEV…`), which
caps interface objects. `vtepAddress` was removed again, and FortiGate 2 is
back on `port2` as the VXLAN source. The clients still cannot reach their
gateways.

Steering the advertisement from the FortiGate cannot fix this. SR Linux
does not accept a BGP route whose prefix contains its own next hop. spine1
receives `10.23.0.0/24` (and, in a test, `10.23.0.1/32`) from next hop
`10.23.0.1` and marks it not valid. spine2 does the same with
`10.24.0.0/24` from `10.24.0.1`. Each spine accepts only the other link's
subnet, so the leaves always reach `10.23.0.1` through spine2. A test on
2026-10-07 sent the `/32` to spine1 only, using a route-map out to spine2.
spine2 dropped it, but spine1 marked it not valid, so the leaves had no
route to it. That test was rolled back.

Two fixes remain:

- A licensed FortiGate 2 with the loopback VTEP. `10.252.0.2/32` with next
  hop `10.23.0.1` or `10.24.0.1` does not contain its next hop, so both
  spines accept it, and the loopback answers on either port.
- On the fabric: each spine also advertises its own FortiGate link subnet
  to the leaves, spine1 `10.23.0.0/24` and spine2 `10.24.0.0/24`. The
  direct path is shorter, so the leaves reach `10.23.0.1` through spine1.
  That changes the fabric underlay export, which the Fabric owns. Client-to-client traffic also needs a FortiGate
policy between `vxlan200` and `vxlan201`. The existing policies are
`port2` to `port3` only.

Palo Alto leaves Advanced Networking empty. The FortiGate 1 leaf cable is
untagged until the VLAN-per-VDOM cutover. On FortiGate 2 the spine links
carry the underlay, not a client VLAN.

Credentials stay in Secrets (`username`, `password`). Examples use `replace-me`.

Firewall communication is the vendor API only. Palo Alto uses the XML API
(`/api/`). FortiGate uses the REST API (`/api/v2`). There is no firewall CLI
or SSH session. These firewalls do not stream gNMI. A Palo Alto API error
does not include the request URL, which carries the password or API key
(fixed in v1.4.0).

## PAN policy discovery

Every Firewall gets a Firewall Policy Report of the same name. Nothing is
configured per policy: the firewall defines it, and EDA shows all of it.
An address group in an exported rule becomes the GroupTag of exactly the
same name, derived by the report unless the operator already has one. Name
groups in lower case on the firewall: since v1.8.3 an upper-case name
rejects every rule that uses it (GROUP_NAME_NOT_LOWERCASE). Each member must
equal an IRB or routed-interface subnet whose attachments carry only that
GroupTag; a `/32` is rejected (HOST_MEMBER_NOT_SUPPORTED).
Where each GroupTag attaches is an ordinary Microsegmentation App
AssociationPolicy that the operator owns; in `clab-pan-d3l` they are
`examples/07-microseg-tags.yaml` (`eda-red` on VLAN `pan-inside`, `eda-blue`
on `pan-outside`, `eda-green` on `fg-inside`).

The Palo Alto fixtures are `scripts/fw-pan-policy-fixtures.sh colour`:
client1 `10.31.1.10` is RED, client2 `10.31.2.10` is BLUE, client3
`10.21.1.10` is GREEN, and `10.31.2.0/24` is SECURE. Three rules at the top
carry `eda-export-to-gbp`: `EDA-RED-to-BLUE-ALLOW` (tcp-web),
`EDA-RED-to-SECURE-ALLOW` (tcp-8443), and `EDA-RED-to-GREEN-DENY`. The
seven earlier fixtures follow, then the lab allow-all, so traffic is
unchanged. `fw-pan-policy-fixtures.sh align` (v1.8.3) adds static groups
`eda-red`, `eda-blue` and `eda-green` of the zone `/24`s and points RED to
BLUE and RED to GREEN at them; RED to SECURE keeps `EDA-RED` and
`EDA-SECURE` and is rejected.

The Firewall's `spec.policyReport` (v1.8.5) asks for the report: only a
Firewall with it Enabled gets a Firewall Policy Report, and Disabled
deletes it. Reports are read-only in the EDA UI and API; the collector
creates them. The Firewall's `spec.policyGeneration` then builds the
translation as one MicroSegmentationPolicy, `fw-<firewall>`, next to any
operator policies. Both default to Disabled; generation alone keeps the
translation as a preview:

```bash
kubectl -n clab-srl-leaf-spine-dcgw patch firewalls.firewall.eda.labs palo-alto --type merge -p '{"spec":{"policyReport":"Enabled","policyGeneration":"Enabled"}}'
```

Live result on 2026-11-01, PAN config revision 19: 11 rules, 9 exported.
All six groups become derived GroupTags. EDA-RED, EDA-BLUE and EDA-GREEN
resolve through their AssociationPolicies; EDA-SECURE, `web-servers` and
`dag-web` are not associated and stay visible with GROUPTAG_NOT_ASSOCIATED. `EDA-RED-to-BLUE-ALLOW` becomes two Accept entries (TCP 80,
443) and `EDA-RED-to-GREEN-DENY` one Drop entry in `fw-palo-alto`. The model
is vendor neutral: a FortiGate report shows its VDOM scope and
section-label marker, and is UNAVAILABLE until the FortiGate reader ships.
See [POLICY-GATES.md](POLICY-GATES.md).

Since v1.9.1 the policy derives as soon as the rules are committed. A group
whose GroupTag has no AssociationPolicy yet, but whose members are whole
fabric subnets, is NOT_ATTACHED: its rules translate over the virtual
networks of those subnets and match nothing until the operator attaches the
GroupTag. Live on 2026-11-05, five rules from `scripts/pan-demo-rules.py`
and no AssociationPolicies gave `fw-palo-alto` with six entries over
`fw-pan-inside`, every flow still open, and the fifth rule (to a `/32`
group) rejected with `IDENTITY_UNRESOLVED`.

## Default route (v1.8.6)

An inside FirewallInterface can send the zone's default route to the
firewall. Set `spec.defaultRoute.mode`:

| Mode | What is written | Status |
|------|-----------------|--------|
| None (default) | Nothing | — |
| FabricStatic | StaticRoute `<interface>-default`: 0.0.0.0/0 in the VNET router, next hop the firewall, on the attachment leaf. Optional `bfd`. Nothing on the firewall | Configured, or Warning when a FortiGate default leaves through a management interface |
| FirewallBGP | The firewall advertises 0.0.0.0/0 over the interface's BGP peer only. Optional `firewallNextHop` adds the firewall's own static default | Advertised, Pending or Blocked |

FirewallBGP is allowed only from a routing context with no management in
it. On the Palo Alto that is a virtual router with no interface whose
management profile allows more than ping (MGT is out of band, so the lab
qualifies). On a FortiGate it needs a data VDOM; the lab interfaces are in
root, the management VDOM, so it is Blocked and the FortiGate is not
touched. FabricStatic works on both.

```bash
kubectl -n clab-srl-leaf-spine-dcgw patch firewallinterfaces.firewall.eda.labs palo-alto-inside --type merge -p '{"spec":{"defaultRoute":{"mode":"FirewallBGP","firewallNextHop":"10.31.12.1"}}}'
kubectl -n clab-srl-leaf-spine-dcgw patch firewallinterfaces.firewall.eda.labs palo-alto-inside --type merge -p '{"spec":{"defaultRoute":null}}'
```

On the Palo Alto every object is named `eda-default`, and the inside peer
moves to peer group `eda-default`. An export rule keeps 0.0.0.0/0 off
group `eda`, so the outside VRF never learns it. Each commit restarts the
Palo Alto BGP sessions for a few seconds.

## WATCH steering (v1.8.8, hybrid v1.8.9)

Tag an enabled Palo Alto security rule `eda-watch` and commit. EDA then
sends the traffic between the rule's source and destination subnets through
the firewall, in both directions. Remove the tag and commit to stop. A DAG
is not needed: the trigger is the rule tag, and the collector reads only the
committed config, so nothing happens until the commit.

The collector writes one row per subnet pair to the Firewall Policy Report,
under Derived, Steering. With Policy Generation Enabled, the report intent
builds one Configlet per leaf, `fw-steer-<firewall>-<node>`. It holds a
next-hop group `fw-steer-<firewall>` to the firewall interface in that VRF,
and one policy-based routing policy per workload subinterface. The firewall
routes the traffic back out the same interface (intrazone hairpin), where no
policy applies, and the leaf delivers it.

A row is STEERED only when:

- each side is a subnet, host or range inside an IRB or routed subnet (the
  row shows that Fabric Subnet);
- both subnets are on the same router (same-VRF hairpin only);
- the two containing subnets differ (bridged traffic in one subnet cannot be
  policy routed);
- the firewall has an interface on that router, and neither subnet is the
  firewall's own link.

Anything else is REFUSED with the reason (`NOT_IN_FABRIC_SUBNET`,
`SAME_SUBNET`, `DIFFERENT_ROUTERS`, `NO_FIREWALL_INTERFACE`,
`FIREWALL_LINK`, `ANY_SOURCE` and others). The subinterface names come from
the IRBInterfaceState and RoutedInterfaceState the Services App writes.

### Hybrid WATCH (v1.8.9)

The rule says where watched traffic goes; a runtime tag says who is watched.
Make the rule's source a dynamic address group, for example `eda-watched`
matching `'eda-security-watch'`. Each IP registered with that tag through
the User-ID API (from a SOAR, a SIEM or a PAN Auto-Tag action) is steered
alone as a `/32`, and its return traffic too. Registering or unregistering
needs no commit: the collector reads `registered-ip` and `dag-runtime` on
every poll, and a membership change is a new derived hash and transaction.
A dynamic group with no members gives the row **ARMED**, `NO_MEMBERS`, and
nothing is steered.

Steered packets reach the firewall before the leaf's group-based Drop
entries apply, so for a watched host the firewall is the enforcement point:
in the lab, SSH from a watched RED host to BLUE is denied by the PAN's
exported deny rule, not by the leaf. The collector therefore checks each
STEERED pair and adds a warning when the PAN would not hold the traffic to
the fabric policy:

- `WATCH_FALLTHROUGH_ALLOW`: the first rule that covers all of the pair (any
  application, any service) is an allow;
- `WATCH_NO_DENY`: no rule covers all of the pair;
- `WATCH_ALLOW_NOT_IN_FABRIC`: an allow before the covering deny overlaps
  the pair but is not tagged `eda-export-to-gbp`.

Zones are not part of the check. Warnings do not stop the steering.

Prototype limits: routed services only, and the Configlet creates `static`
and `policy-forwarding` in the VRF. A VRF that already has EDA static
routes, for example Default Route FabricStatic, is not supported. A
product needs the Push Pull Provider first; development work for the FW
Integration App is tracked for sometime in 2027.

The layered demo, from an empty PAN rule base to the hybrid watch and back,
is [DEMO-HYBRID-WATCH.md](DEMO-HYBRID-WATCH.md) (`scripts/fw-demo.sh`). The
v1.8.8 rule-tag runbook is [DEMO-WATCH-STEERING.md](DEMO-WATCH-STEERING.md),
and the full demo is [DEMO.md](DEMO.md).

## What the UI shows

The Firewalls page reads the state database, not `kubectl`. The collector
(`fwstatus`) polls the vendor API and writes a `FirewallReport`. The report
state script copies that onto the Firewall and each FirewallInterface:

```python
eda.update_cr(
    schema=eda.Schema(group="firewall.eda.labs", version="v1alpha1", kind="Firewall"),
    name=name,
    status={...},
)
```

`eda.Schema` is required. The Firewall and FirewallInterface state scripts
do not publish a hardcoded `Up`. Every kind in the app, including
`FirewallReport` and `FirewallInventory`, needs a `status` object in its
OpenAPI schema. Without that, `GET /openapi/v3/apps/firewall.eda.labs/v1alpha1`
returns 500 (`OpenApiGenFailed`, `did not find status for ... kind <Kind>`),
and the UI drops the whole Firewalls category. The data API still answers,
so `kubectl` and EQL look fine. v1.3.3 shipped Firewall Inventory without
`status` and hit this. v1.3.5 fixes it. The report spec must name every field the
collector writes (`health`, `bgp`, `events`, `interfaces`, and the rest).
`x-kubernetes-preserve-unknown-fields` does not satisfy the state controller.

`kubectl` status and `fwstatus` with `FWSTATUS_STATE_DB=1` write a different
store. They do not fill the page. Do not run that publisher from `eda-toolbox`.

### Querying status with EQL

Yes. The status the report state script writes is in the EDA database
(EDB), so EQL reads it the same way the page does. Query it from the EDA
Queries page, or with `edactl -n clab-pan-d3l query` in `eda-toolbox`:

```text
.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewall fields [ name, status.operationalState, status.health, status.bgp ]
.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallinterface fields [ name, status.operationalState, status.message, status.services ]
.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallreport fields [ name, spec.lastChecked, spec.health ]
.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallinventory fields [ spec.firewall, spec.type, spec.value ]
.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallinterface fields [ name, status.configState, status.configDetail, status.commitJob, status.appliedAt ]
.namespace.resources.cr.firewall_eda_labs.v1alpha1.firewallpolicyreport fields [ name, spec.sourceHealth, spec.generation, status.policy, status.entries, status.translated ]
```

Add `where ( name = "fortigate-2" )` after the field list to pick one
firewall. EQL wants `fields [ ... ]` before `where ( ... )`. The fabric
side of the FortiGate 2 sessions is node state:

```text
.namespace.node.srl.network-instance.protocols.bgp.neighbor fields [ peer-address, peer-as, session-state ] where ( .namespace.node.name = "spine1" )
```

The State Engine cannot call the firewall HTTPS API. The collector does.
It runs as Deployment `eda-fwstatus` in `eda-system`. Installing the app
does not start that Deployment. `spec.configureFirewall` on an interface
pushes that NIC, including `spec.vlanID`, its eBGP neighbor, and any
Advanced Networking services through the vendor API. Off is observe only.
Fabric AS is the peer AS on the firewall. Firewall AS is the firewall local AS. The collector originates a default route only for an interface with Default Route FirewallBGP (v1.8.6). The Virtual Network field lists virtual networks that already exist in the namespace. It does not create one.

## States

The page field `status.operationalState` is this app's rollup, not a vendor
enum. `fwstatus` computes it from the API:

| Rollup | Health | When |
|--------|--------|------|
| `Up` | 100 | API login succeeded and every configured NIC is up |
| `Degraded` | 80 | API ok, and a NIC is up but degraded: its BGP session is not Established, or its address or zone does not match |
| `Degraded` | 70 | API ok, and at least one NIC is down |
| `Degraded` | 40 | API login failed |
| `Degraded` | 50 | The API was attempted without credentials |
| `Down` | 0 | API unreachable |
| `Unknown` | 0 | No credentials, or the NIC was missing from the API response |

EDA cannot show a tooltip on a list cell, so the Firewalls list explains
health in place:

- **Health** shows the value with its meaning from the table above, for
  example `80 · interface degraded`.
- **Health Reason** (`status.healthReason`) is the live cause from the last
  poll. Each interface that is not up is listed with its cause, for example
  `port2: BGP 10.21.0.254 Active; port3: BGP 10.22.0.254 Active`. Below 50
  it is the API error. It is empty at 100.

A NIC `operationalState` is `Up`, `Down`, `Degraded`, or `Unknown`. The port
state comes from the vendor API. When that FirewallInterface has BGP, `Up`
also requires the neighbor in that NIC subnet to be `Established`. A port
that is up with the session down is `Degraded`. An interface without BGP
stays on the port state. The list shows the same circle icon as other EDA
resources: `ArrowUpCircle` for Up, `AlarmCircle` for Degraded,
`ArrowDownCircle` for Down, and `RemoveCircle` for Unknown.

FortiGate interface state is CMDB `system/interface` field `status`: `up` or
`down`. Palo Alto interface state is the operational XML `state` or
`status`: `up` or `down`. The collector reads `show interface all` (v1.4.1).
It lists each port under `hw` with its state and again under `ifnet` with
its running address and zone, and the two are merged by name. v1.4.0 and
earlier read `show interface hardware`, which has no address or zone, so
the Palo Alto observed address was always empty.

Separate from the operational state, `status.configState` says whether the
firewall runs the interface spec: NotManaged, Pending, Committing, Applied,
Verified, Failed, or Removing. The list shows it as the Config column. The
states and the read-back are in [SUMMARY.md](SUMMARY.md#apply-confirmation).
On 2026-11-01 all four live interfaces were Verified. The two FortiGate 2
interfaces have been deleting since 2026-10-27 and wait for its API, so they
have no config state.

BGP remains a separate list, `status.bgp[].state`, with the session string
from the API. That list does not replace the NIC rollup above. Palo Alto is
`show routing protocol bgp peer` `<status>`. FortiGate is
`/api/v2/monitor/router/bgp/neighbors` field `state`. Both return the BGP
state name. `Established` is the up session. The other names those APIs
return are `Idle`, `Connect`, `Active`, `OpenSent`, and `OpenConfirm`.

Published in `dtrichards01/private-catalog-eda` as
`ghcr.io/dtrichards01/private-eda-registry/firewall:v1.4.0`
(digest `sha256:0cfba2e90801b4564e8c8cc669efceabbec305bc42916908f614d27f06e28a0f`).
The collector image is `ghcr.io/dtrichards01/private-eda-registry/fwstatus:v1.4.1`
(digest `sha256:02f0c07fb046d66f76382ee64bd779bb96af51375b4ffa6c789c87a4da51a60f`).
It polls every 30 seconds (`-interval 30s` in `deploy/collector.yaml`).
The UI category is **Firewalls**. Firewall, Node, and Virtual Network are
dropdowns. Interface under Attachment or Advanced Networking lists the
interfaces of the selected node. Once Firewall is set, the Firewall
Interface name lists that firewall's physical ports and Tenant lists its
virtual systems or VDOMs. Both lists come from `FirewallInventory` rows the
collector writes, one row per port or tenant, because EDA autocomplete
returns one value per row and cannot read a list inside one object.

On 2026-10-05 the Palo Alto Firewall Interfaces were deleted in EDA before
the collector had recorded the push, so the box kept `10.31.1.1/24`,
`10.31.2.1/24`, zones `inside` and `outside`, profile `eda-ping`, and BGP
peer group `eda`. Those were removed through the API. The physical
`ethernet1/1` and `ethernet1/2` remain, with no address.

On 2026-10-07 `palo-alto-inside` and `palo-alto-outside` were recreated
from `examples/03-interfaces.yaml`, and Configure Firewall was then turned
on. The collector pushed the addresses, zones, and eBGP. Both interfaces
are Up with BGP established, Palo Alto health is 100, and client1 and
client2 reach `10.31.1.1` and `10.31.2.1`. FortiGate 1 still
has `port2` `10.21.0.1/24` and `port3` `10.22.0.1/24` in VDOM `root`.
FortiGate 2 still has `port2` `10.23.0.1/24` and `port3` `10.24.0.1/24`.
Both FortiGates are `multi-vdom` and only `root` exists. The license allows
one extra VDOM. Do not factory-reset, and do not add a default route.
