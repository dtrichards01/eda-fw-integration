#!/bin/bash
# Read-only: eda_common calls embedded in edabuilder templates.
strings /home/clab/tools/edabuilder-v26.8.1-linux-amd64 | grep -E 'eda\.(update_cr|get_cr|list_crs|delete_cr|Schema)\(' | sort -u | head -30
echo "-- around update_cr"
strings -n 20 /home/clab/tools/edabuilder-v26.8.1-linux-amd64 | grep -E 'update_cr|get_cr\(|list_crs' | sort -u | head -30
