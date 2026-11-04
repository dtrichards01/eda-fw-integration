#!/bin/bash
# Read-only: per SR Linux node, map VNI and route-target to network-instances; flag sharing across projects.
set -u
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 -o BatchMode=yes nokia@100.124.186.51 'python3 -' <<'PY'
import re, subprocess
from collections import defaultdict
names = subprocess.run(["docker", "ps", "--format", "{{.Names}}"], capture_output=True, text=True).stdout.split()
nodes = sorted(n for n in names if re.fullmatch(r"(srl-leaf-\d|srl-spine-\d|dcgw-\d)", n))
vni_use = defaultdict(set)   # vni -> {(node, ni)}
rt_use = defaultdict(set)    # rt  -> {(node, ni)}
for n in nodes:
    def cli(c):
        return subprocess.run(["docker", "exec", n, "sr_cli", "-d", c], capture_output=True, text=True, timeout=60).stdout
    vx = {}
    for m in re.finditer(r"vxlan-interface (\d+) ingress vni (\d+)", cli("info flat from running tunnel-interface vxlan0")):
        vx["vxlan0." + m.group(1)] = int(m.group(2))
    for m in re.finditer(r"network-instance (\S+) vxlan-interface (\S+)", cli("info flat from running network-instance * vxlan-interface *")):
        ni, vif = m.group(1), m.group(2)
        if vif in vx:
            vni_use[vx[vif]].add((n, ni))
    for m in re.finditer(r"network-instance (\S+) protocols bgp-vpn bgp-instance \d+ route-target (?:export|import)-rt (\S+)", cli("info flat from running network-instance * protocols bgp-vpn")):
        rt_use[m.group(2)].add((n, m.group(1)))
def proj(ni):
    return "fw" if ni.startswith("fw-") else "other"
print("nodes:", " ".join(nodes))
bad = 0
for label, use in (("VNI", vni_use), ("RT", rt_use)):
    for k in sorted(use, key=str):
        nis = {ni for _, ni in use[k]}
        if len({proj(x) for x in nis}) > 1:
            bad += 1
            print(f"SHARED {label} {k}: " + ", ".join(sorted(f"{nd}:{ni}" for nd, ni in use[k])))
print("fw VNIs:", sorted((k, sorted({ni for _, ni in v})) for k, v in vni_use.items() if any(proj(ni) == "fw" for _, ni in v)))
print("all VNIs in use:", sorted(vni_use))
print("all RTs in use:", sorted(rt_use))
print("cross-project collisions:", bad)
PY
