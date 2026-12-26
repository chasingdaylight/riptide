#!/usr/bin/env bash
# Fetches the build's dependencies before the jobs that build, trying again
# after a pause, as a dropped connection would else fail the run. A package
# whose hash is not build.zig.zon's fails at once. Run from the repository's root.
set -euo pipefail
tries=5
for ((try = 1; ; try++)); do
  if out=$(zig build --fetch=needed 2>&1); then
    [ -z "$out" ] || echo "$out"
    exit 0
  fi
  echo "$out"
  if grep -q "hash mismatch" <<< "$out"; then
    echo "::error::a dependency is not the one build.zig.zon names"
    exit 1
  fi
  if ((try == tries)); then
    echo "::error::the dependencies could not be fetched in $tries tries"
    exit 1
  fi
  echo "::warning::fetching the dependencies failed (try $try of $tries); trying again"
  sleep $((try * 10))
done
