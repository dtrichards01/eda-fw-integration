#!/bin/bash
# Read-only: late mentions of the Palo Alto Firewall Interfaces.
T=/mnt/c/Users/darrenri/.cursor/projects/c-Users-darrenri-Projects-eda-fw-integration/agent-transcripts/8f656921-1728-459f-b6a1-e5ed9386aba0/8f656921-1728-459f-b6a1-e5ed9386aba0.jsonl
awk 'NR>2250' "$T" | grep -n -o -E ".{0,300}palo-alto-(inside|outside).{0,300}" | cut -c1-650 | tail -12
