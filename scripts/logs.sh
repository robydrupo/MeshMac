#!/bin/sh
# Prints MeshMac's diagnostic log: Bluetooth events, frame types and sizes, timings and errors.
# It never contains message text, names, keys, positions or packet contents, so it is safe to attach to an issue.
#   scripts/logs.sh          # the last hour
#   scripts/logs.sh 15m      # the last 15 minutes (any `log show --last` value: 30s, 2h, 1d)
exec log show --style compact --info --last "${1:-1h}" \
  --predicate 'subsystem == "io.github.robydrupo.MeshMac" AND process == "MeshMac"'
