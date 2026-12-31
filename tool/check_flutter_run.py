"""Fail on empty, partial or failed Flutter test runs. Never print raw events."""
import json
import sys
from pathlib import Path

kind, filename = sys.argv[1:]
minimum = {"unit": 1, "shell": 12, "android": 3, "ios": 2}[kind]
passed = set()
skipped = set()
complete = False

with Path(filename).open(encoding="utf-8", errors="replace") as stream:
    for line in stream:
        if not line.startswith("{"):
            continue
        event = json.loads(line)
        if not isinstance(event, dict):
            continue
        tag = event.get("type")
        if tag == "error" or (tag == "done" and not event.get("success")):
            raise SystemExit("Flutter reported a failure")
        if tag == "done":
            complete = True
        if tag != "testDone" or event.get("hidden"):
            continue
        if event.get("result") != "success":
            raise SystemExit("Failed test")
        (skipped if event.get("skipped") else passed).add(event["testID"])

# The renderer termination probe runs only on Android.
if not complete or len(passed) < minimum or len(skipped) > (1 if kind == "ios" else 0):
    raise SystemExit(f"Incomplete {kind} run (passed={len(passed)}, skipped={len(skipped)})")
print(f"{kind} passed={len(passed)}, skipped={len(skipped)}")
