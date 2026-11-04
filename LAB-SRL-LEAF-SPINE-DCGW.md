# Lab: srl-leaf-spine-dcgw (Talos #2)

Snapshot 2026-11-02. One containerlab carries three independent test
projects. They share the fabric, nodes and underlay, and nothing else: each
has its own VNETs, clients and ports, and no project's tests depend on
another's.

| Project | Repo | What it validates |
|---------|------|-------------------|
| DCI | `eda-dci-lab` | Two data centres joined over an SR-MPLS WAN: L3 hub-and-spoke through RouterInterconnects, L2 stretch through BridgeDomainInterconnects |
| Service tenancy | `EDA-vnet-multitenancy-app` | Tenant namespaces that build their own VNETs on ports the Platform grants them, isolated from each other |
| Firewall and microsegmentation | `eda-fw-integration` | The `firewall.eda.labs` app: firewall NICs and BGP from EDA, status read back, firewall rules learnt and built as Microsegmentation objects |

## Access

| Item | Value |
|------|-------|
| EDA UI | `https://100.124.186.55/` (core 26.8.1, apps v7) |
| kubectl | on `nokia@100.124.186.51` (k0r4), context `admin@eda-compute-cluster` |
| Containerlab host | k0r4 `100.124.186.51`. SR Linux nodes are `docker exec <node> sr_cli` |
| Firewall VMs | Palo Alto on k0r4 (`https://100.124.186.51:8444`). FortiGate 1 and 2 on `100.124.186.50` (`:8443`, `:8445`) |

## Topology

| Namespace | Fabric | Nodes |
|-----------|--------|-------|
| `clab-srl-leaf-spine-dcgw` | `pod-1` (DC1, overlay AS 65401, spines AS 101), `pod-2` (DC2) | `srl-leaf-1` to `srl-leaf-8`, `srl-spine-1` to `srl-spine-4`, `dcgw-1`, `dcgw-2` (DC1 border leaves) |
| `clab-srl-dcgw-wan` | `backbone-simulation` | `dcgw-3`, `dcgw-4` (DC2 gateways, standalone, AS 64906), `sros-pe-1`, `sros-pe-2` (WAN, IS-IS L2 + SR-ISIS) |

```mermaid
flowchart LR
  subgraph dc1 [DC1 pod-1]
    l14[srl-leaf-1..4]
    s12[srl-spine-1/2]
    gw12[dcgw-1/2]
  end
  subgraph wan [WAN clab-srl-dcgw-wan]
    pe[sros-pe-1/2]
    gw34[dcgw-3/4]
  end
  subgraph dc2 [DC2 pod-2]
    l58[srl-leaf-5..8]
    s34[srl-spine-3/4]
  end
  l14 --- s12 --- gw12 --- pe --- gw34 --- s34 --- l58
  pan[Palo Alto] --- l14
  fg1[FortiGate 1] --- l14
  fg2[FortiGate 2] --- s12
```

## Who owns what

Change only your own project's rows. A new test gets new VNETs, new clients
or client interfaces, and spare ports. It never reuses another project's.

| Project | VNETs | Clients | Leaf ports |
|---------|-------|---------|------------|
| DCI | `vnet-1`, `vnet-2` (hub), `vnet-5`, `vnet-3`, `vnet-4`, `vnet-mh-l2-avtep`; RICs `router-interconnect-vnet-1/5` (pod NS) and `-vnet-2` (WAN NS); BDIs `bd-interconnect-vnet-3` (pod NS), `-vnet-4` (WAN NS) | `client-1`, `client-2`, `client-4`, `client-5`, `client-6`, `client-10-avtep` (eth1 / bond0), `client-3`, `client-7`, `client-8` | client ports e1-5 / e1-6 on leaf-1/2/4/5/6, the leaf-3/4 LAG |
| Tenancy | `tenant-a/vnet-a`, `tenant-b/vnet-b` (namespaces `tenant-a`, `tenant-b`) | `client-1`, `client-2` on eth2 `10.99.0.0/24` (tenant-a demo) | granted leaf-2 e1-5, leaf-1 e1-6; Tenant Interfaces leaf-1 e1-21, leaf-3/4 e1-20 |
| Firewall | `fw-pan-inside`, `fw-pan-outside`, `fw-fg-inside`, `fw-fg-outside` | `fw-demo-red-1`, `fw-demo-red-2`, `fw-demo-blue-1`, `fw-demo-green-1` (lab `fw-demo`), `fw-client-pan-outside`, `fw-client-fg-inside`, `fw-client-fg-outside` | leaf-1..4 e1-30 (firewall links), leaf-1 e1-22..25 (`fw-demo` hosts), leaf-2/3/4 e1-31 (firewall clients), spine-1/2 e1-11 (FortiGate 2) |

The tenancy demo uses the second NIC (eth2) of the DCI clients `client-1` and
`client-2`. Their eth1 stays on the DCI services; tenancy never touches it.

`vnet-10` is the object for the main-branch merge request and approval demo,
so `Unknown` between demos is normal. The service-to-demo map for the whole
lab is `eda-branch-lab/docs/TALOS2-SERVICES-AND-DEMOS.md`. The `client-*-site-*` containers belong to
the separate `clab-3-site-bl-spine` lab on the same host.

Shared items, used by everyone:
- **Fabric and underlay:** `pod-1`, `pod-2`, the WAN, and the namespace pools.
- **FortiGate 2's underlay sessions:** they sit on the shared spines and advertise only `10.23.0.0/24` and `10.24.0.0/24`. They carry no services.

## Scenario 1: DCI

**Design:**
- **L3 hub and spoke:** spokes `vnet-1` (`172.16.101.0/24`, leaf-1/2, anycast `.254`) and `vnet-5` (`172.16.151.0/24`, leaf-4) reach the hub `vnet-2` (`172.16.201.0/24`, leaf-5/6 in DC2) across the WAN.
- **Route targets:** `vnet-1` exports `target:1:100` and `vnet-5` exports `target:1:105`. The hub imports both and exports `target:1:101`, which only the spokes import.
- **Isolation:** the spokes can't reach each other.
- **L2 stretch:** `vnet-3` and `vnet-4` stretch `172.16.105.0/24` between data centres through the BDIs.
- **Split namespaces:** the DC2 gateways and their interconnects live in the WAN namespace and reference the pod services across namespaces.

| Test | Expected | 2026-11-02 |
|------|----------|------------|
| client-1 (vnet-1) to client-5 (hub) | pass | 0% loss |
| client-5 (hub) to client-1 | pass | 0% loss |
| client-4 (vnet-5) to client-5 (hub) | pass | 0% loss |
| client-1 (vnet-1) to client-4 (vnet-5) | fail, spoke isolation | 100% loss |
| client-1 to client-2 (same VNET, two leaves) | pass | 0% loss |
| client-3 to client-7 (L2 stretch, `172.16.105.0/24`) | pass | 0% loss |
| Interconnects | Up | RIC vnet-1, vnet-5, vnet-2 and BDI vnet-3, vnet-4 all Up |

The full suite lives in `eda-dci-lab`: `scripts/validate-dci-split.sh` (9 checks) and `DCI_PROFILE=eda-srl pytest eda-validate -m connectivity`. The WAN underlay check is `show network-instance default tunnel-table` on a DCGW (`sr-isis`).

## Scenario 2: Service tenancy

**Design:**
- **Tenants:** the `tenancy.dtrichards01.github.io` app creates `tenant-a` and `tenant-b` as namespaces.
- **Ports:** the Platform admin grants ports to a tenant (GrantedInterface).
- **Tenant VNETs:** each tenant user builds its VNET in its own namespace with its own EVI, VNI and tunnel-index ranges.
- **Services:** this uses a Services fork (v7.0.1-xns) for cross-namespace bridge interfaces and status.
- **Isolation:** both tenants use the same subnet, and isolation is what stops traffic between them.

| Test | Expected | 2026-11-02 |
|------|----------|------------|
| tenant-a `vnet-a` | Up, client-1 and client-2 ping on eth2 | Up |
| tenant-b `vnet-b` | Up. tenant-b is the second tenant for the multi-tenant use case and the new App. Its edge port is cabled to an idle placeholder container (see Caveats) | Up |
| Cross-tenant ping | fail | last run 12/12 as expected (2026-10-29) |
| Tenant UI scope | each user sees only its namespace | users `tenant-a`, `tenant-b` |

The findings and the gap list are in `EDA-vnet-multitenancy-app/docs/nokia-issues-triage.md` and `nokia-exec-summary.md`.

## Scenario 3: Firewall and microsegmentation

**Design:**
- **App:** `firewall.eda.labs` v1.8.2 with its collector `eda-fwstatus` (both in `eda-system`). This is a lab prototype; a product needs the Push Pull Provider first; development work for the FW Integration App is tracked for sometime in 2027.
- **Firewall zones:** each firewall zone is its own EVPNVXLAN VNET on one leaf. The client port (e1-31) goes to a bridge domain and an IRB `.1/24`. The firewall port (e1-30) is a /30 routed interface with eBGP that exports local routes only.
- **Paths:** inside and outside share no routes, so the firewall is the only path between them.

| Firewall | Inside | Outside |
|----------|--------|---------|
| Palo Alto (AS 65100) | `fw-pan-inside`, srl-leaf-1, RED `10.31.1.0/24` (red-1 `.10`, red-2 `.11`), BLUE `10.31.3.0/24` (blue-1 `.10`), GREEN `10.31.4.0/24` (green-1 `.10`), link `10.31.11.0/30` | `fw-pan-outside`, srl-leaf-4, client `10.31.2.10`, link `10.31.12.0/30` |
| FortiGate 1 (AS 65201) | `fw-fg-inside`, srl-leaf-3, client `10.21.1.10`, link `10.21.11.0/30` | `fw-fg-outside`, srl-leaf-2, client `10.21.2.10`, link `10.21.12.0/30` |
| FortiGate 2 (AS 65202) | `srl-spine-1` e1-11 `10.23.0.0/24`, default router `router-srl-spine-1`, IPv4 + EVPN | `srl-spine-2` e1-11 `10.24.0.0/24`, `router-srl-spine-2` |

**What the app does:**
1. **Configures the firewalls:** a FirewallInterface sets the firewall NIC, zone and BGP through the vendor API. Its `status.configState` reads back to Verified.
2. **Reports status:** the collector reports firewall health, interfaces and BGP, which appear as Firewall and FirewallReport.
3. **Learns policy:** the collector reads the Palo Alto rules tagged `eda-export-to-gbp` into the FirewallPolicyReport `palo-alto`.
4. **Builds Microsegmentation objects:** with `policyGeneration: Enabled`, each address group becomes a GroupTag (`EDA-RED` becomes `eda-red`). The rules become one MicroSegmentationPolicy, `fw-palo-alto`. The operator owns the AssociationPolicies: `eda-red` on VLAN `fw-pan-inside`, `eda-blue` on `fw-pan-outside` and `eda-green` on `fw-fg-inside` (`firewall/examples/07-microseg-tags.yaml`).

| Test | Expected | 2026-11-02 |
|------|----------|------------|
| Firewalls `palo-alto`, `fortigate`, `fortigate-2` | Up, health 100 | Up 100 (all three) |
| Six FirewallInterfaces | Verified | Verified |
| Firewall BGP (4 leaf, 2 spine) | Established | Established |
| PAN inside to outside, and back, ping | pass | 0% loss both ways |
| PAN tcp/22 | dropped by PAN rule `eda-deny-ssh-c1-c2` | timed out |
| PAN tcp/80, tcp/443 | passed by the PAN (host refuses) | refused |
| FortiGate 1 inside to outside, and back | pass | 0% loss both ways |
| PAN zone to FortiGate zone | no path | 100% loss |
| Policy report | generation Enabled, 3 entries, 2 translated, 6 GroupTags | as expected; red, blue, green resolve, the other three are GROUPTAG_NOT_ASSOCIATED |
| GBP ACL | only in the firewall VNETs | 43 lines each in `fw-pan-inside`, `fw-pan-outside`, `fw-fg-inside`; 0 in `bd-1`, `bd-5`, `bd-mh-l2-avtep` |

Points to make in a demo:
- **Default action is allow.** A traffic flow that matches no Microsegmentation entry is forwarded. Neither the app nor SR Linux has a default-action setting (`firewall/docs/POLICY-GATES.md`).
- **The group tag is lost at a firewall hop.** Traffic that crosses a firewall arrives untagged, so the firewall decides it, not the fabric.
- **FortiGate policy reports:** they show UNAVAILABLE (VENDOR_READER_NOT_IMPLEMENTED), because only the Palo Alto rule reader exists.
- **FortiGate 2:** it shows the EVPN underlay only; it has no client segment.

The firewall docs are `firewall/docs/README.md`, `SUMMARY.md`, `POLICY-GATES.md` and `CHANGELOG.md`. The lab manifests are `dcgw-fw-links.yaml` and `dcgw-fw-vnets.yaml` at the repo root.

## Isolation checks (run after any change)

| Check | Expected | 2026-11-02 |
|-------|----------|------------|
| Firewall prefixes (`10.21/16`, `10.31/16`, `10.23/24`, `10.24/24`) in DCI VRFs `router-1`, `router-3` | none | 0 |
| client-1 (DCI) to `10.31.1.10` (firewall client red-1) | fail | 100% loss |
| group-based-policy in DCI bridge domains | none | 0 lines |
| DCI spoke isolation (client-1 to client-4) | fail | 100% loss |
| EVI, VNI or route target shared between a firewall object and a DCI or tenancy object, read from the switches | none | 0 |

**Use explicit EVI and VNI values.** The DCI VNETs set EVI 100 to 109, VNI 200 to 209 and `target:1:10x` by hand. The pools (`evi-pool` from 100, `vni-pool` from 200) don't reserve those numbers, so pool-allocated VNETs got the same ones. Until 2026-11-02, all 8 firewall routers and bridge domains collided with DCI objects, and `fw-pan-outside-vrf` shared the DCI stitch target `target:1:101`. `dcgw-fw-vnets.yaml` now sets them explicitly:

| Zone | VRF EVI and VNI | Bridge domain EVI and VNI |
|------|-----------------|---------------------------|
| fw-pan-inside | 3111 | 3101 (RED); `fw-pan-blue` 3103, `fw-pan-green` 3104 |
| fw-pan-outside | 3112 | 3102 |
| fw-fg-inside | 3211 | 3201 |
| fw-fg-outside | 3212 | 3202 |

The route target is `target:1:<evi>`. Any new VNET in this lab takes explicit values from its own block. `scripts/fw-vni-audit.sh` reads the EVI, VNI and route targets from the switches and reports any shared between projects. `scripts/fw-vni-verify.sh` runs the ping checks in the table above.

## Caveats

- **Firewall clients are not in the topology file.** `fw-client-pan-outside` and the FortiGate clients are plain containers (`--network none`, label `fw-test=client`) cabled with `containerlab tools veth`. A containerlab redeploy or a container restart loses their e1-31 cable.
- **Palo Alto inside demo hosts are their own containerlab lab.** `fw-demo` (`fw-demo-hosts.clab.yml`, run with `bash scripts/fw-demo-hosts.sh deploy|status|destroy`) has red-1, red-2, blue-1 and green-1 on srl-leaf-1 e1-22..25, with srl-leaf-1 as an `ext-container`: deploying or destroying the lab adds or removes only those cables, and leaves the leaf and the DCI topology alone. blue-1 and green-1 run nginx. A host container restart loses its cable; `deploy` re-creates it. The earlier `fw-client-pan-inside`, `fw-client-pan-inside-2` (host2) and routed interface `fw-pan-inside-host2` on e1-32 are retired (2026-11-04).
- **Tenancy spare ports have placeholder cables.** Since 2026-11-02, leaf-1 e1-20 and e1-21 and leaf-2/3/4 e1-20 are each cabled to an idle container `tnt-port-leaf-N-e1-M` (label `tnt-test=spare-port`, `--network none`, no IP address) with `containerlab tools veth`. These cables put every production interface Up. Like the firewall clients, a redeploy or a container restart loses them. To re-cable, run the host's `containerlab` through a privileged helper container (`docker run --privileged --pid=host --net=host --entrypoint chroot <image> /proc/1/root containerlab tools veth create -a srl-leaf-1:e1-20 -b tnt-port-leaf-1-e1-20:eth1`), because `sudo` needs a password on k0r4. To use a port for a real tenant client, delete its placeholder container first.
- **Firewall cables cross hosts.** Each firewall NIC reaches its leaf through a host bridge on k0r4. The FortiGate cables also run over VXLAN 10021 to 10024 to `.50`. None of these are EDA objects.
- **FortiGate 1's static default route predates this work.** It has a static default via port1 for management NAT. Leave it as it is.
- **The firewall VNETs show Degraded while a client cable is down.** Their IRB is on one leaf.
