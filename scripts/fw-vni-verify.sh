#!/bin/bash
# Read-only: firewall, DCI and isolation checks after the firewall EVI/VNI change.
set -u
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 -o BatchMode=yes nokia@100.124.186.51 'bash -s' <<'REMOTE'
K="kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw"
loss() { docker exec "$1" ping -c 3 -W 1 "$2" 2>&1 | grep -oE '[0-9]+% packet loss' || echo "error"; }
tcp() { docker exec "$1" timeout 6 bash -c "echo > /dev/tcp/$2/$3" 2>&1 | grep -oE 'refused|timed out' | head -1 || true; }
ip1() { docker exec "$1" ip -4 -o addr show dev eth1 2>/dev/null | awk '{print $4}' | cut -d/ -f1; }
echo "=== EDA ==="
$K get bridgedomains.services.eda.nokia.com --no-headers | awk '{print $1, $2, $3, $4, $(NF-1)}'
$K get virtualnetworks.services.eda.nokia.com --no-headers | awk '{print $1, $2}' | tr '\n' ' '; echo
$K get firewallinterfaces.firewall.eda.labs -o custom-columns=N:.metadata.name,C:.status.configState --no-headers 2>/dev/null | tr '\n' ' '; echo
echo "=== firewall BGP (leaf side) ==="
for p in "srl-leaf-1 fw-pan-inside-vrf" "srl-leaf-4 fw-pan-outside-vrf" "srl-leaf-3 fw-fg-inside-vrf" "srl-leaf-2 fw-fg-outside-vrf"; do
  set -- $p
  echo "$1 $2: $(docker exec $1 sr_cli -d "show network-instance $2 protocols bgp neighbor" 2>/dev/null | grep -oE 'established|active|connect|idle' | sort | uniq -c | tr '\n' ' ')"
done
echo "=== firewall traffic ==="
echo "pan-inside -> pan-outside  $(loss fw-client-pan-inside 10.31.2.10)"
echo "pan-outside -> pan-inside  $(loss fw-client-pan-outside 10.31.1.10)"
echo "pan tcp/22  $(tcp fw-client-pan-inside 10.31.2.10 22)  (expect timed out)"
echo "pan tcp/80  $(tcp fw-client-pan-inside 10.31.2.10 80)  (expect refused)"
echo "pan tcp/443 $(tcp fw-client-pan-inside 10.31.2.10 443)  (expect refused)"
echo "fg-inside -> fg-outside    $(loss fw-client-fg-inside 10.21.2.10)"
echo "fg-outside -> fg-inside    $(loss fw-client-fg-outside 10.21.1.10)"
echo "pan zone -> fg zone        $(loss fw-client-pan-inside 10.21.2.10)  (expect 100%)"
echo "=== DCI ==="
C1=$(ip1 client-1); C2=$(ip1 client-2); C3=$(ip1 client-3); C4=$(ip1 client-4); C5=$(ip1 client-5); C7=$(ip1 client-7)
echo "ips c1=$C1 c2=$C2 c3=$C3 c4=$C4 c5=$C5 c7=$C7"
echo "client-1 -> client-5 hub   $(loss client-1 $C5)"
echo "client-5 -> client-1       $(loss client-5 $C1)"
echo "client-4 -> client-5 hub   $(loss client-4 $C5)"
echo "client-1 -> client-4       $(loss client-1 $C4)  (expect 100%)"
echo "client-1 -> client-2       $(loss client-1 $C2)"
echo "client-3 -> client-7 L2    $(loss client-3 $C7)"
echo "=== isolation ==="
echo "client-1 -> 10.31.1.10     $(loss client-1 10.31.1.10)  (expect 100%)"
echo "client-5 -> 10.21.1.10     $(loss client-5 10.21.1.10)  (expect 100%)"
for n in srl-leaf-1 srl-leaf-2 srl-leaf-4 srl-leaf-5 dcgw-1 dcgw-3; do
  for ni in router-1 router-2 router-3; do
    c=$(docker exec $n sr_cli -d "show network-instance $ni route-table ipv4-unicast summary" 2>/dev/null | grep -cE ' 10\.(31|21)\.|10\.2[34]\.0\.0')
    [ "$c" != "0" ] && echo "LEAK $n $ni fw-prefixes=$c"
  done
done
echo "DCI VRF fw-prefix check done"
echo "bd-2 remote VTEPs on leaf-5: $(docker exec srl-leaf-5 sr_cli -d 'show tunnel-interface vxlan0 vxlan-interface 504 bridge-table unicast-destinations destination' 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ' | sort -u | tr '\n' ' ')"
REMOTE
