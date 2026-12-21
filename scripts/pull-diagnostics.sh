#!/usr/bin/env bash
# Copies the Debug build's diagnostics off a connected iPhone and prints them.
# They hold timings, sizes and errors, never dictated text.
# Usage: scripts/pull-diagnostics.sh <device name or UDID>
set -euo pipefail
device="${1:?usage: pull-diagnostics.sh <device name or UDID>}"
out="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/build/diagnostics"
mkdir -p "$out"
xcrun devicectl device copy from --device "$device" \
  --domain-type appGroupDataContainer --domain-identifier group.com.bvj303.shorthand \
  --source Library/Caches/diagnostics.log --destination "$out/diagnostics.log" --quiet
cat "$out/diagnostics.log"
