#!/bin/bash
# Read-only: what the Palo Alto XML API returns for policy discovery. Rules, tags, address objects and groups,
# services, dynamic group runtime membership, registered IPs, config version and Panorama/shared scope.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
python3 - << 'PY'
import ssl, urllib.parse, urllib.request, re, time
ctx = ssl._create_unverified_context()
B = "https://127.0.0.1:8444/api/"
def call(params):
    t = time.time()
    body = urllib.request.urlopen(B + "?" + urllib.parse.urlencode(params), context=ctx, timeout=90).read().decode("utf-8", "replace")
    return body, time.time() - t
key = re.search(r"<key>([^<]+)</key>", call({"type": "keygen", "user": "admin", "password": __import__("subprocess").check_output("kubectl --context admin@eda-compute-cluster -n clab-srl-leaf-spine-dcgw get secret palo-alto-admin -o jsonpath={.data.password} | base64 -d", shell=True).decode()})[0]).group(1)
sq = lambda t, n=700: re.sub(r"\s+", " ", t)[:n]
dev = "/config/devices/entry[@name='localhost.localdomain']"
v = dev + "/vsys/entry[@name='vsys1']"
def cfg(label, xpath, action="show"):
    body, dt = call({"type": "config", "action": action, "xpath": xpath, "key": key})
    print("== %s (%s, %.1fs, %d bytes)" % (label, action, dt, len(body)))
    print("  ", sq(body))
def op(label, cmd, n=700):
    body, dt = call({"type": "op", "cmd": cmd, "key": key})
    print("== %s (op, %.1fs, %d bytes)" % (label, dt, len(body)))
    print("  ", sq(body, n))
op("system info", "<show><system><info></info></system></show>", 400)
cfg("security rules", v + "/rulebase/security")
cfg("tags", v + "/tag")
cfg("shared tags", "/config/shared/tag")
cfg("address", v + "/address")
cfg("address-group", v + "/address-group")
cfg("service", v + "/service")
cfg("service-group", v + "/service-group")
cfg("shared address", "/config/shared/address")
cfg("pre/post rulebase from Panorama (pushed)", "/config/panorama")
op("panorama status", "<show><panorama-status></panorama-status></show>", 300)
op("dynamic address groups runtime", "<show><object><dynamic-address-group><all></all></dynamic-address-group></object></show>")
op("registered IPs", "<show><object><registered-ip><all></all></registered-ip></object></show>")
op("config audit versions", "<show><config><audit><info></info></audit></show>", 900)
op("running config version state", "<show><system><state><filter>cfg.general.*</filter></system></state></show>", 900)
op("effective rule order (hit count)", "<show><rule-hit-count><vsys><vsys-name><entry name='vsys1'><rule-base><entry name='security'><rules><all/></rules></entry></rule-base></entry></vsys-name></vsys></rule-hit-count></show>", 900)
PY
REMOTE
