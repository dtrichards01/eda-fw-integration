# EDA firewall integration (`firewall.eda.labs`)

A Nokia EDA app that brings external firewalls into the fabric. It onboards
Palo Alto and FortiGate firewalls, learns the policy committed on the
firewall, enforces the parts the fabric can enforce as EDA microsegmentation,
and sends chosen hosts through the firewall for full inspection.

> **Status: lab prototype, not a product.** A product needs the Push Pull
> Provider first; development work for the FW Integration App is tracked for
> sometime in 2027. In this prototype a collector (`fwstatus`) stands in for
> the Push Pull Provider as the interface between EDA and the firewall APIs.

Current release: **v1.9.2**, installed on the lab EDA (Talos EDA #2,
namespace `clab-srl-leaf-spine-dcgw`). See the
[changelog](firewall/docs/CHANGELOG.md).

## What it does

| Capability | Summary | Vendors |
|------------|---------|---------|
| **Onboarding** | A `Firewall` (vendor, management URL, credential Secret) and one `FirewallInterface` per NIC. The collector writes the address, VLAN, zone, ping and eBGP neighbour through the vendor API, then confirms they are applied | Palo Alto, FortiGate |
| **Monitoring** | Health, ports, BGP sessions and apply state, read through the vendor API every 30 seconds and shown on report resources | Palo Alto, FortiGate |
| **FortiGate as an EVPN VTEP** | A FortiGate cabled to the spines joins the EVPN overlay: eBGP with the `evpn` family, and the VNI, EVI and route target of an EDA virtual network written to the FortiGate | FortiGate |
| **Firewall policy to fabric microsegmentation** | Rules tagged `eda-export-to-gbp` are read from the committed rulebase, classified one by one, and the fabric-safe ones become a MicroSegmentationPolicy `fw-<firewall>` with GroupTags named after the firewall's address groups | Palo Alto (FortiGate reader not built) |
| **Hybrid WATCH** | A rule tagged `eda-watch` makes EDA steer its traffic through the firewall with policy-based routing on the leaf. With a dynamic address group as the source, tagging one IP on the firewall steers only that host, with no commit | Palo Alto |

The guiding idea is that the security team writes policy once, on the
firewall. EDA says, rule by rule, what the fabric enforces and what has to
stay on the firewall, and the operator still decides where each GroupTag
attaches in the fabric.

## How it works

```mermaid
flowchart LR
  subgraph fw [Firewall]
    rules[Committed rules and address groups]
    rt[Runtime: User-ID registered IPs]
  end
  subgraph eda [EDA]
    col[Collector fwstatus]
    rep[FirewallPolicyReport]
    intent[Report config intent]
    ms[GroupTags and MicroSegmentationPolicy fw-firewall]
    steer[Steering Configlet fw-steer-firewall-node]
    op[Operator: AssociationPolicies]
  end
  leaf[SR Linux leaf: group-based policy and PBR]
  rules -->|vendor API, read only| col
  rt --> col
  col -->|classify and translate| rep
  rep --> intent
  intent --> ms
  intent --> steer
  op --> ms
  ms --> leaf
  steer --> leaf
  leaf -.->|watched hosts only| fw
```

1. **Learn.** For each Firewall with Policy Report enabled, the collector
   reads the committed rulebase and objects, never the candidate config. It
   writes them to a `FirewallPolicyReport` named after the Firewall. The
   report is read-only and created only by the collector.
2. **Classify.** Every exported rule gets one classification and its reasons:

   | Classification | Meaning |
   |----------------|---------|
   | `FABRIC_ENFORCEABLE` | An allow the fabric enforces |
   | `FABRIC_ENFORCEABLE_DENY` | A deny the fabric enforces |
   | `NGFW_REQUIRED` | Needs the firewall: App-ID, User-ID, URL, HIP or security profiles |
   | `UNSUPPORTED` | Can't be translated, for example a `/32` group (`HOST_MEMBER_NOT_SUPPORTED`), an upper-case group name, or a rule whose meaning depends on rule order (`PRECEDENCE_AMBIGUOUS`) |

3. **Translate.** Each address group maps to the GroupTag of exactly the same
   name, and each group member must equal a fabric subnet (an IRB or
   routed-interface subnet). Fabric-safe rules become entries of one
   MicroSegmentationPolicy, `fw-<firewall>`, one for one, with nothing
   merged or widened. GroupTags are built only for groups that a translated
   rule uses.
4. **Build.** With Policy Generation enabled, the report's config intent
   emits the GroupTags and the policy as derived, read-only resources. The
   policy exists as soon as the rules are committed. Its groups show
   `NOT_ATTACHED`, and it matches traffic once the operator's
   AssociationPolicies attach each GroupTag to its VLAN.
5. **Steer (optional).** STEERED rows on the report become a Configlet per
   leaf: a next-hop group to the firewall and policy-based routing on the
   source and destination gateways, so both directions go through the
   firewall.

Two behaviours to know:

- **The fabric has no implicit deny.** Traffic that no entry matches is
  forwarded, so a firewall rule that allows only some ports doesn't block
  the rest on the fabric. Only explicit deny rules do.
- **No firewall writes from policy.** Policy learning is read-only. The
  collector writes to a firewall only for the interfaces you onboard, and it
  commits only its own changes, never someone else's pending edits.

Full rules, gates and lab evidence:
[POLICY-GATES.md](firewall/docs/POLICY-GATES.md).

## Resources

| Kind | Who writes it | Purpose |
|------|---------------|---------|
| `Firewall` | Operator | Vendor, fabric, management URL, credential Secret, and the Policy Report and Policy Generation switches |
| `FirewallInterface` | Operator | One firewall NIC: classic attachment (leaf port, existing VNET, VLAN, eBGP) or advanced networking (spine VTEP, EVPN services) |
| `FirewallReport` | Collector | Health, ports and BGP state per firewall |
| `FirewallInventory` | Collector | One row per firewall port and per tenant (vsys or VDOM), read from the firewall. They feed the Interface name and Tenant autocomplete in the UI |
| `FirewallPolicyReport` | Collector | The learnt policy, per-rule classification, groups, the derived policy and the steering rows |

The app does not create virtual networks, routers or edge ports. Build the
VNET first, then point the `FirewallInterface` at it.

## Repository layout

| Path | Contents |
|------|----------|
| `firewall/manifest.yaml` | The EDA app manifest (`firewall.eda.labs`, image tag per release) |
| `firewall/api/`, `firewall/crds/`, `firewall/openapiv3/` | API types, CRDs and the OpenAPI schemas the EDA UI renders |
| `firewall/intents/` | MicroPython intents: `firewall`, `firewallinterface`, `firewallreport`, `firewallpolicyreport` (derives the GroupTags, policy and steering Configlets) |
| `firewall/cmd/fwstatus/`, `firewall/internal/` | The Go collector: vendor API clients (`probe`), status, the EDA store client (`edkstore`) and the policy evaluator (`policy`) |
| `firewall/deploy/collector.yaml` | Collector Deployment and RBAC |
| `firewall/examples/` | Example Firewalls, interfaces, Secrets, AssociationPolicies and one AppInstaller per release |
| `firewall/docs/` | All documentation, listed below |
| `scripts/` | Build, publish, demo and lab scripts (bash and Python, run from WSL) |
| Repo root `*.yaml`, `*.clab.yml` | Lab fabric objects (`dcgw-fw-vnets.yaml`, `dcgw-fw-links.yaml`) and containerlab files, including the demo hosts `fw-demo-hosts.clab.yml` |

## Getting started

### Prerequisites

- Nokia EDA with the Microsegmentation app, on an SR Linux EVPN fabric. VNET
  routers must be `EVPNVXLAN`, because group-based policy is written under the
  VRF's bgp-evpn instance.
- `edabuilder` (v26.8.1 in this lab) and a container registry for the app
  and collector images, plus an EDA app catalog. This repo publishes to
  `ghcr.io/dtrichards01/private-eda-registry` and the catalog
  `private-catalog-eda`.
- Go (1.26 here) to build and test the collector, and Python 3 for the
  scripts.
- Firewalls reachable on their management API: Palo Alto XML API, FortiGate
  REST API.

### Install

1. **Publish and install a release.** From WSL in the repo root:

   ```bash
   bash scripts/fw-publish.sh v1.9.2
   ```

   This builds and pushes both images, publishes the catalog, replaces the
   AppInstaller, and rolls out the collector with its RBAC. Image tags are
   never reused. `firewall/manifest.yaml`, `firewall/deploy/collector.yaml`
   and `firewall/examples/05-install-<version>.yaml` must all name the
   version.

2. **Create the credential Secrets** from
   [`04-secrets.example.yaml`](firewall/examples/04-secrets.example.yaml) and
   fill in your own credentials. Never commit real ones.

3. **Onboard the firewalls and their NICs** with
   [`01-palo-alto.yaml`](firewall/examples/01-palo-alto.yaml),
   [`02-fortigate.yaml`](firewall/examples/02-fortigate.yaml) and
   [`03-interfaces.yaml`](firewall/examples/03-interfaces.yaml), adjusted
   to your fabric.

4. **Turn on policy translation** on a Palo Alto Firewall:

   ```yaml
   spec:
     policyReport: Enabled       # learn and classify the exported rules
     policyGeneration: Enabled   # build fw-<firewall> and its GroupTags
   ```

5. **On the firewall,** name address groups in lower case, one fabric
   subnet per group. Tag the rules that the fabric should enforce with
   `eda-export-to-gbp`, then commit.

6. **In EDA,** attach each GroupTag with an AssociationPolicy on the VLAN (or
   bridge interface) of its subnet. An IRB interface is not enough: it tags
   the gateway, not the hosts. Example:
   [`08-demo-associations.yaml`](firewall/examples/08-demo-associations.yaml).

### Try the demo

The demo runs from an empty Palo Alto rulebase up to one host inspected by
the firewall while its neighbour stays on the fabric, then resets. The scripts
are written for this lab: they run from WSL and reach the cluster through the
lab's kubectl host, so edit the host, paths and namespace at the top of each
before using them elsewhere.

```bash
bash scripts/fw-demo-hosts.sh status   # the red, blue and green demo hosts
bash scripts/fw-demo.sh baseline       # reset the PAN and EDA
bash scripts/fw-demo.sh rules          # layer 1: PAN rules; EDA derives fw-palo-alto
bash scripts/fw-demo.sh associate      # layer 2: attach the GroupTags
bash scripts/fw-demo.sh test           # what the leaf now enforces
bash scripts/fw-demo.sh watch-rule     # layer 4: arm the watch rule
bash scripts/fw-demo.sh tag red-1      # layer 5: steer only red-1 through the PAN
bash scripts/fw-demo.sh baseline       # back to the start
```

To add only the demo rules, without the rest of the demo, run
`python3 ~/fw-demo/pan-demo-rules.py add` on the lab host, and `remove` to take
them away. It adds four rules EDA translates and one it rejects on purpose
(a `/32` group). Every step also has a UI path and a manual clean-up in the
guide: [DEMO-HYBRID-WATCH.md](firewall/docs/DEMO-HYBRID-WATCH.md).

## Development

Collector tests (from `firewall/`):

```bash
gofmt -l . && go vet ./... && go test ./...
```

The policy tests run against Palo Alto XML API responses captured from the
lab (`firewall/internal/policy/testdata/pan`, captured with
`scripts/fw-pan-policy-capture.sh`).

Things that are easy to get wrong:

- The intents run on EDA's MicroPython runtime: no `typing`, `urllib`,
  `ipaddress`, `ssl` or `__future__`, and `eda.update_cr` needs
  `eda.Schema`.
- `FirewallPolicyReport`'s CRD and OpenAPI are generated. After changing
  `policy.Report`, run `python3 scripts/fw-policy-report-crd.py`.
- A version change means delete and recreate the AppInstaller, which
  `fw-publish.sh` does. A tag that has been pushed is never pushed again.
- Firewall I/O goes through the vendor API only, never the firewall CLI or
  SSH.

## Documentation

| Doc | For |
|-----|-----|
| [SUMMARY.md](firewall/docs/SUMMARY.md) | The two use cases, the resources and intents, the collector, and what a product would need |
| [README.md](firewall/docs/README.md) | Operational detail: topology, addressing, the UI, states and the WATCH steering internals |
| [POLICY-GATES.md](firewall/docs/POLICY-GATES.md) | How a firewall rule becomes fabric policy, every check and reason, and the lab evidence per gate |
| [DEMO-HYBRID-WATCH.md](firewall/docs/DEMO-HYBRID-WATCH.md) | Step-by-step layered demo with a run sheet, UI steps, expected output, clean-up and troubleshooting |
| [DEMO.md](firewall/docs/DEMO.md) | The full Firewalls demo agenda: monitoring, onboarding, policy, default route, WATCH |
| [ACI-FORTINET-VS-EDA-HYBRID.md](firewall/docs/ACI-FORTINET-VS-EDA-HYBRID.md) | Positioning against Cisco ACI with the Fortinet SDN connector |
| [DEMO-WATCH-STEERING.md](firewall/docs/DEMO-WATCH-STEERING.md) | The earlier v1.8.8 rule-tag WATCH runbook (legacy) |
| [CHANGELOG.md](firewall/docs/CHANGELOG.md) | Every release and what was verified live |
| [LAB-SRL-LEAF-SPINE-DCGW.md](LAB-SRL-LEAF-SPINE-DCGW.md) | The shared lab fabric these firewalls sit in |

## Limits

- **Policy learning is Palo Alto only.** FortiGate reports show
  `VENDOR_READER_NOT_IMPLEMENTED`. FortiGate onboarding, monitoring and the
  EVPN VTEP work.
- **One-for-one translation** under the built-in profile `microseg-1to1/1`:
  IPv4, one source and one destination group per rule, TCP, UDP or any. No
  App-ID, ICMP-only or default-deny translation.
- **Group members must be whole fabric subnets.** Hosts and ranges inside a
  subnet can be watched (steered), but they can't be GroupTags.
- **AssociationPolicies stay with the operator.** EDA never infers where a
  GroupTag attaches from IP addresses.
- **Lab only:** one lab EDA, lab credentials, and a collector that a product
  would replace with the Push Pull Provider.

## Related repositories

- [`eda-microsegmentation-demo`](https://github.com/dtrichards01/eda-microsegmentation-demo) is the
  Microsegmentation app demos (tests A to H) on the same fabric, with its own
  GroupTags (`ms-red`, `ms-blue`, `ms-green`).
- [`eda-branch-lab`](https://github.com/dtrichards01/eda-branch-lab) contains the lab's services and demos reference,
  `docs/TALOS2-SERVICES-AND-DEMOS.md`: which client is cabled where, the
  addressing, and every service, the firewall demo included.
- [`private-catalog-eda`](https://github.com/dtrichards01/private-catalog-eda)
  is the EDA app catalog this app is published to.
