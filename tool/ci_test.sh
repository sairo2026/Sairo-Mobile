#!/usr/bin/env bash
# Keep device output and synthetic data in the job's temporary directory.
set -euo pipefail
kind=$1
shift
events="$RUNNER_TEMP/$kind-events.jsonl"
if [[ "$kind" == shell ]]; then
  ready="$RUNNER_TEMP/loopback-tls.log"
  python3 tool/loopback_tls.py > "$ready" 2>&1 &
  fixture=$!
  trap 'kill "$fixture" 2>/dev/null || true' EXIT
  for _ in {1..50}; do
    if grep -qx ready "$ready"; then break; fi
    kill -0 "$fixture"
    sleep 0.2
  done
  grep -qx ready "$ready"
fi
exit_code=0
if [[ "${RUNNER_OS:-}" == macOS && ("$kind" == shell || "$kind" == ios) ]]; then
  python3 tool/ios_test_run.py "$kind" "$@" || exit_code=$?
else
  flutter test --machine "$@" >"$events" 2>&1 || exit_code=$?
fi
if ((exit_code != 0)); then
  # Only static source coordinates are useful in the public job summary.
  python3 - "$events" <<'PY'
import re, sys
from pathlib import Path
with Path(sys.argv[1]).open(encoding="utf-8", errors="replace") as lines:
    locations = set()
    for line in lines:
        locations.update(re.findall(r'\b(?:shell_test|web_app_test|android_real_test)\.dart:\d{1,5}', line))
print("Test failed", *sorted(locations)[:8])
PY
  python3 tool/flutter_failure_stage.py "$events" || true
  exit "$exit_code"
fi
python3 tool/check_flutter_run.py "$kind" "$events"
