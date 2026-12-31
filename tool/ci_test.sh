#!/usr/bin/env bash
# Keep device output and synthetic data in the job's temporary directory.
set -euo pipefail
kind=$1
shift
events="$RUNNER_TEMP/$kind-events.jsonl"
if ! flutter test --machine "$@" >"$events" 2>&1; then
  # Only static source coordinates are useful in the public job summary.
  python3 - "$events" <<'PY'
import re, sys
from pathlib import Path
with Path(sys.argv[1]).open(encoding="utf-8", errors="replace") as lines:
    locations = set()
    for line in lines:
        locations.update(re.findall(r'\b(?:shell_test|web_app_test)\.dart:\d{1,5}', line))
print("Test failed", *sorted(locations)[:8])
PY
  exit 1
fi
python3 tool/check_flutter_run.py "$kind" "$events"
