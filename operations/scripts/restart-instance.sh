#!/usr/bin/env bash
# Usage: restart-instance.sh INSTANCE PLANNED_AT
set -euo pipefail

instance="$1"
planned_at="$2"

# An instance started after the plan already uses the new configuration.
started_at="$(incus query "/1.0/instances/$instance?project=$INCUS_PROJECT" | jq --raw-output .last_used_at)"
if [[ "$started_at" > "$planned_at" ]]; then
  exit 0
fi

# Some applications ignore the shutdown signal, and incus then waits forever.
incus restart --timeout 120 "$instance" || incus restart --force "$instance"

if [ "$instance" = postgres ]; then
  timeout 300 bash -c 'until incus exec postgres -- pg_isready --quiet --host 127.0.0.1; do sleep 2; done'
fi
