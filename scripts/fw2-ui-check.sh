#!/bin/bash
set -eu
KEY=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$KEY"
chmod 600 "$KEY"
trap 'rm -f "$KEY"' EXIT
ssh -i "$KEY" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
set -eu
echo "-- pid --"
if [ -f /home/ubuntu/fw-vms/fg2.pid ]; then
  pid=$(sudo cat /home/ubuntu/fw-vms/fg2.pid)
  echo "pidfile $pid"
  if sudo kill -0 "$pid" 2>/dev/null; then echo running; else echo dead; fi
  echo "-- cpu --"
  ps -p "$pid" -o pid,etime,pcpu,pmem,stat,cmd --no-headers | cut -c1-200 || true
else
  echo "no pidfile"
fi
echo "-- listen --"
sudo ss -lntp | awk '$4 ~ /:8443$|:8445$/'
echo "-- curl 8445 --"
curl -k -sS -m 8 -o /dev/null -w "8445 http=%{http_code} time=%{time_total} err=%{errormsg}\n" https://127.0.0.1:8445/ || true
echo "-- curl 8443 --"
curl -k -sS -m 8 -o /dev/null -w "8443 http=%{http_code} time=%{time_total}\n" https://127.0.0.1:8443/ || true
echo "-- qemu hostfwd --"
ps -eo args | grep fg2.qcow2 | grep -v grep | tr ' ' '\n' | grep -E 'hostfwd|uuid|file=' || true
REMOTE
