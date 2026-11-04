#!/bin/bash
# Unstick the Palo Alto commit queue.
#   pause    scale the collector to 0 and show what owns it
#   restart  restart one PAN process via the XML API (PROC=management-server|configd)
#   status   PAN version, unfinished jobs, pending changes
#   commit   one commit, then poll that job to completion
#   resume   scale the collector back to 1
set -eu
MODE="${1:-status}"
PROC="${PROC:-management-server}"
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 "MODE=$MODE PROC=$PROC bash -s" << 'REMOTE'
set -u
K="kubectl --context admin@eda-compute-cluster -n eda-system"
case "$MODE" in
pause)
  $K get deploy eda-fwstatus -o jsonpath='{.metadata.ownerReferences}{"\n"}{.metadata.labels}{"\n"}'
  $K scale deploy eda-fwstatus --replicas=0
  sleep 30
  $K get deploy eda-fwstatus -o jsonpath='replicas={.spec.replicas} ready={.status.readyReplicas}{"\n"}'
  $K get pods -l app=eda-fwstatus 2>/dev/null
  exit 0 ;;
resume)
  $K scale deploy eda-fwstatus --replicas=1
  $K rollout status deploy eda-fwstatus --timeout=180s
  exit 0 ;;
esac
python3 - << 'PY'
import os, re, ssl, time, urllib.parse, urllib.request
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
mode, proc = os.environ["MODE"], os.environ["PROC"]
def call(params, timeout=90):
    return urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=timeout).read().decode("utf-8", "replace")
def keygen():
    return re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})).group(1)
sq = lambda t, n=1500: re.sub(r"\s+", " ", t)[:n]
key = keygen()
op = lambda cmd: call({"type": "op", "cmd": cmd, "key": key})
def unfinished():
    out = []
    for j in re.findall(r"<job>(.*?)</job>", op("<show><jobs><all></all></jobs></show>"), re.S):
        f = lambda t: (re.search("<%s>([^<]*)</%s>" % (t, t), j) or [None, ""])[1]
        if f("status") != "FIN":
            out.append((f("id"), f("type"), f("status"), f("progress")))
    return out
if mode == "status":
    print("version", re.search(r"<sw-version>([^<]+)", op("<show><system><info></info></system></show>")).group(1))
    u = unfinished()
    print("unfinished jobs", len(u), u[:3], "..." if len(u) > 3 else "")
    print("pending changes", sq(op("<check><pending-changes></pending-changes></check>"), 200))
elif mode == "restart":
    print("restart", proc)
    print(" ", sq(op("<debug><software><restart><process><%s></%s></process></restart></software></debug>" % (proc, proc)), 400))
    for i in range(40):
        time.sleep(15)
        try:
            key = keygen()
            u = unfinished()
            print("api back after %ds; unfinished jobs %d %s" % ((i + 1) * 15, len(u), u[:3]))
            break
        except Exception as e:
            print("  waiting", type(e).__name__)
elif mode == "commit":
    r = call({"type": "commit", "cmd": "<commit></commit>", "key": key})
    print(" ", sq(r, 300))
    m = re.search(r"<job>(\d+)</job>", r)
    if m:
        for i in range(60):
            time.sleep(10)
            j = op("<show><jobs><id>%s</id></jobs></show>" % m.group(1))
            st = re.search(r"<status>([^<]+)", j).group(1)
            prog = re.search(r"<progress>([^<]*)", j).group(1)
            print("  job", m.group(1), st, prog)
            if st == "FIN":
                print(" ", sq(j, 2000))
                break
PY
REMOTE
