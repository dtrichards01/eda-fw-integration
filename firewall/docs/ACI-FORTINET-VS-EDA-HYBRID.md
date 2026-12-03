# Cisco ACI + Fortinet vs EDA hybrid (positioning)

Companion to [SUMMARY.md](SUMMARY.md) and [POLICY-GATES.md](POLICY-GATES.md). Captures how Fortinet’s native **Cisco ACI SDN Connector** story compares to the **EDA firewall prototype** hybrid (fabric GBP + NGFW + WATCH)—for customer and architecture audiences.

**Prototype scope:** lab on Talos EDA `#2`, `clab-srl-leaf-spine-dcgw`; FortiGate **policy learn** not implemented (`VENDOR_READER_NOT_IMPLEMENTED`); Palo Alto is the policy→fabric reference path.

---

## Fortinet + Cisco ACI (one paragraph)

Fortinet integrates with Cisco ACI through the Security Fabric **SDN Connector**, which uses **APIC’s northbound API** so FortiGates (or **FortiManager** at scale) learn **tenants, application profiles, EPGs, and endpoint IPs** instead of hand-maintained address lists. The connector keeps **dynamic FortiGate address objects** in sync as workloads join or leave EPGs; **security admins still define rules**, services, and inspection profiles—automation updates **membership**, not policy approval. Integration can be **direct on the FortiGate** or **central on FortiManager** (objects, policy packages, deploy). **ACI** continues to orchestrate connectivity and **contracts on the fabric**; **FortiGate** inspects only traffic the design **steers** through it (L3Out, VLAN/VRF, service insertion, etc.)—complementary roles, not “all traffic through the firewall.”

---

## EDA hybrid (one paragraph)

EDA treats the **NGFW as an input and an enforcement point**: the collector **learns** committed rules and groups (Palo Alto today), classifies each exported rule, and optionally derives **GroupTags** and **MicroSegmentationPolicy** on **SR Linux EVPN**. **Simple L4** rules tagged for export can be enforced on the **fabric**; **App-ID, profiles, and similar** stay **`NGFW_REQUIRED`** on the firewall; **`eda-watch`** (PAN lab) **steers** chosen hosts or prefixes through the FW while neighbours on the same subnet can stay **direct**. The operator still defines **where GroupTags attach** (AssociationPolicies). The collector **pushes** L3/BGP/VXLAN to FortiGate for onboarding; it does **not** replicate ACI’s **APIC → dynamic FortiGate objects** model.

---

## Diagram — customer (simple)

Three ideas: **learn** from firewall (and operator fabric intent), **enforce on fabric** where rules are fabric-safe, **enforce on NGFW** for depth and watched flows.

```mermaid
flowchart LR
  subgraph learn [Learn]
    FW[Firewall policy and groups]
    OP[Operator: tag attachment on fabric]
  end

  subgraph split [EDA decides]
    REP[Policy report and classification]
  end

  subgraph enforce [Enforce]
    FAB[Fabric GBP / EVPN]
    NGFW[NGFW inspection]
  end

  FW --> REP
  OP --> FAB
  REP -->|L4 exportable| FAB
  REP -->|NGFW required| NGFW
  REP -->|WATCH| NGFW
  FAB -.->|steered flows only| NGFW
```

---

## Diagram — architecture (technical)

Contrast with **APIC → fabric contracts + dynamic FortiGate objects**. EDA: **Firewall learn → FirewallPolicyReport** → GroupTags, GBP, steering, and NGFW-only rules.

```mermaid
flowchart TB
  subgraph aci ["Typical ACI plus FortiGate"]
    APIC[APIC]
    EPG1[EPG-WEB]
    EPG2[EPG-APP]
    EPG3[EPG-DB]
    CONTRACT[Contracts on fabric]
    FW_FG[FortiGate NGFW]
    APIC --> EPG1
    APIC --> EPG2
    APIC --> EPG3
    EPG1 --> CONTRACT
    EPG2 --> CONTRACT
    EPG3 --> CONTRACT
    APIC -.->|dynamic address membership| FW_FG
    CONTRACT -.->|optional steered flows| FW_FG
  end

  subgraph eda ["EDA hybrid plan"]
    subgraph inputs ["Inputs to EDA"]
      OP[Operator: VNETs, subnets, AssociationPolicies]
      FW_IN[Firewall learn: rules, address groups, export tag]
      FW_RT[Runtime optional: DAG registered IPs, User-ID tags]
    end

    REPORT[FirewallPolicyReport]
    GT[GroupTags]
    GBP[MicroSegmentationPolicy on fabric]
    FABRIC[SR Linux EVPN / GBP enforce]
    NGFW[NGFW: App-ID, profiles, NGFW_REQUIRED]
    STEER[Steering Configlets: eda-watch]
    FW_BOX[Firewall in path]

    OP --> GT
    FW_IN --> REPORT
    FW_RT --> REPORT
    REPORT --> GT
    REPORT --> GBP
    REPORT --> STEER
    REPORT --> NGFW
    GT --> GBP
    GBP --> FABRIC
    STEER --> FW_BOX
    NGFW --> FW_BOX
    FABRIC -.->|selective PBR / watched flows only| FW_BOX
    FABRIC -.->|direct: fabric-enforceable traffic| FABRIC
  end
```

| EDA path | Meaning |
|----------|---------|
| Operator → GroupTags | AssociationPolicies attach tags to VLANs / interfaces. |
| Firewall learn → Report | Poll vsys/VDOM; rules with `eda-export-to-gbp`; classify. |
| Runtime → Report | WATCH: dynamic group members without commit (PAN lab). |
| Report → GBP | `fw-<firewall>` for fabric-enforceable rules. |
| Report → NGFW | Rules that must stay on firewall. |
| Report → Steering | Per-host or subnet paths through FW. |

**FortiGate:** policy reader not shipped; WATCH proven on **Palo Alto**; FortiGate strong on **onboarding / EVPN VTEP** (use case 2 in [SUMMARY.md](SUMMARY.md)).

---

## Alignment vs divergence (short matrix)

| Topic | ACI + Fortinet | EDA hybrid |
|-------|----------------|------------|
| Fabric segmentation | EPG/contracts (and ESG/uSeg) on ACI leaves | GroupTags + MicroSegmentationPolicy on EVPN |
| Dynamic membership | APIC → **FortiGate dynamic addresses** | FW groups → **GroupTags**; PAN DAG for WATCH; no APIC |
| Policy sync direction | ACI shapes **objects on FW**; rules on FW | **FW rules → fabric GBP** (exportable subset) |
| NGFW-only features | On FortiGate | Explicit **NGFW_REQUIRED** (no fabric allow) |
| Traffic through FW | Design-dependent (L3Out, insertion) | Default much traffic on fabric; **WATCH** selective steer |
| Control plane | APIC, FortiManager | EDA, collector (future Push Pull Provider) |
| “All through FW” | No (typical) | No (by design) |

---

## Advantages of the EDA plan (when it matters)

Not simpler than ACI—**more explicit** about where each rule lives.

1. **Classified hybrid** — Export tag opts in to fabric; rich rules stay on NGFW; reduces “fabric allow” that drops App-ID semantics.
2. **Firewall-as-input to fabric policy** — Suits teams that **author on the NGFW first** and want **GBP to follow**; **not** teams whose source of truth for application boundaries is **APIC only**.

   **What “inverted” means**

   | Direction | ACI + FortiGate (typical) | EDA hybrid |
   |-----------|---------------------------|------------|
   | Authority for *who is in which app group* | **APIC** (EPG/ESG membership) | **Firewall address groups** (+ fabric subnets validated against VNETs) |
   | Sync | **APIC → FortiGate dynamic objects** so NGFW rules can say “EPG-APP → EPG-DB” | **NGFW → EDA** (`FirewallPolicyReport`): exported rules → **GroupTags** + **`fw-<firewall>`** MicroSegmentationPolicy |
   | Fabric policy | **Contracts** (and related) authored in **APIC**, separate from FortiGate rule text | **Derived** from tagged NGFW rules where classed fabric-enforceable; operator still **attaches** GroupTags via AssociationPolicies |

   **Who it fits**

   - **EDA pull:** Security owns the **committed rule base** on PAN (FortiGate when the reader ships). Networking owns **where tags attach** on EVPN. Goal: **one export tag**, fabric GBP tracks firewall changes on poll/commit—without retyping the matrix in a second UI.
   - **ACI push:** Application/network teams define **tiers in APIC**; firewall team references **EPG-shaped dynamic groups** and steers inspection in the NGFW. Goal: **placement and membership track the application map in APIC**; FortiGate does not “publish” fabric contracts.

   **What it is not**

   - Not “ACI is wrong”—it is the right default when **APIC is already the application map**.
   - Not fully automatic fabric topology: EDA still needs **existing VNETs**, **subnet = group member** rules, and **AssociationPolicies** before traffic matches derived GBP (see [POLICY-GATES.md](POLICY-GATES.md)).
   - Not parity today on FortiGate for policy learn (Palo Alto is the reference path in the lab).
3. **Selective inspection** — Same-subnet neighbour can stay direct while one host is steered (WATCH on PAN).
4. **Advantage is Nokia fabric + explicit hybrid—not beating ACI at being ACI** — The value proposition is **intent on SR Linux EVPN under EDA**, with a **declared split** between fabric GBP and NGFW, not a feature checklist against **APIC / EPG / contracts / FortiManager**.

   **“Nokia fabric” here means**

   - **Control plane:** EDA (VNETs, routers, BGP EVPN, GroupTags, Microsegmentation app)—same stack as DCI, edge attach, and lab `clab-srl-leaf-spine-dcgw`, not a connector hung off a foreign SDN.
   - **Onboarding:** `Firewall` / `Firewall Interface` intents plus collector push (L3, eBGP, FortiGate EVPN VTEP use case 2)—fabric and FW attachment are **one product language**.
   - **Enforcement object:** **GBP** on **EVPN VXLAN** (GroupTags, AssociationPolicies, derived `fw-<firewall>`)—not translation of ACI contracts into another UI.

   **“Explicit hybrid” here means**

   - Every exported rule is **classified** (fabric-enforceable, deny, NGFW-only, unsupported)—see [POLICY-GATES.md](POLICY-GATES.md) and `FirewallPolicyReport`.
   - **Policy Report** vs **Policy Generation** switches document what is **read**, **previewed**, and **materialized** on fabric.
   - **WATCH** is an optional third path: fabric forwards most east–west; **selected** flows are steered for inspection without claiming the whole tier transits the FW.

   **What we are not claiming**

   | If the buyer needs… | ACI + Fortinet is the fit | EDA hybrid is the fit |
   |---------------------|---------------------------|------------------------|
   | APIC as application map, EPG tenancy, Cisco leaf policy | **Yes** — mature, vendor-native | **No** — no APIC, no EPG object model |
   | APIC-driven **dynamic FortiGate addresses** at scale | **Yes** — SDN connector / FortiManager | **No** — sync is **FW → fabric GBP**, plus operator tag attach |
   | Single pane for **Cisco** app centric networking | **Yes** | **No** |
   | **Nokia EVPN** fabric already (or planned) + **NGFW-colocated** edge or spine VTEP | Possible with manual/BYO design | **Yes** — prototype scope |
   | **Rule-level** “what may be enforced on fabric vs must stay on FW” | Operational discipline; not the connector’s job | **Yes** — productized in the report |

   **How to say it in a room**

   - **Do not:** “EDA does ACI integration better than Cisco.”
   - **Do:** “On **Nokia EDA fabric**, we **learn NGFW policy**, **derive GBP where safe**, and **keep advanced inspection on the FW**—with **selective steering** when you need per-host depth.”
   - **Do:** “If the fabric **is ACI**, use **Fortinet’s ACI connector**; if the fabric **is EDA EVPN**, use the **firewall app**—different control planes, similar *hybrid intent*, not interchangeable.”

   **Honest limits (prototype)**

   - Lab prototype with a collector stand-in. A product needs the Push Pull Provider first; development work for the FW Integration App is tracked for sometime in 2027 ([SUMMARY.md](SUMMARY.md)).
   - Policy learn **Palo Alto**-complete; **FortiGate** reader not shipped.
   - Does not remove the need for **network design** (VNETs, default route, service insertion / steering)—same class of problem as ACI L3Out / service graph, different knobs.

5. **Multi-vendor firewall path** — Same report/classify pattern (FortiGate reader still pending).

**ACI + Fortinet stays stronger when** the customer is already on **Cisco ACI**, wants **mature APIC → FortiGate object sync**, and **FortiManager** scale—without adopting EDA as the fabric control plane.

**Positioning line:** *ACI optimizes **application placement → firewall objects**. EDA optimizes **firewall policy → fabric GBP + selective NGFW path**, with the split made explicit.*

---

## Misconceptions to avoid

| Statement | Accurate? |
|-----------|-----------|
| ACI does not microsegment; only the FW does | **No** — contracts/EPG policy on fabric is Cisco’s segmentation. |
| Fortinet ACI integration replaces ACI contracts | **No** — it feeds FW objects; ACI still enforces contracts where deployed. |
| EDA sends all traffic through the firewall | **No** — fabric GBP plus optional steering. |
| EDA and Fortinet+ACI are the same architecture | **No** — same *hybrid intent*, different sync direction and fabric model. |

---

## Related docs in this repo

| Doc | Content |
|-----|---------|
| [SUMMARY.md](SUMMARY.md) | Use cases, collector, policy→microsegmentation |
| [POLICY-GATES.md](POLICY-GATES.md) | Classification, GroupTags, generation gates |
| [DEMO-HYBRID-WATCH.md](DEMO-HYBRID-WATCH.md) | Layered PAN demo + WATCH |
| [DEMO.md](DEMO.md) | Firewalls UI demo agenda |

---

*Thread captured 2026-11-19; diagrams are positioning aids, not product commitments.*