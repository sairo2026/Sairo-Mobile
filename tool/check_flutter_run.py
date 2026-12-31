"""Fail on empty, partial or failed Flutter test runs. Never print raw events."""
import json
import os
import sys
from pathlib import Path

kind, filename = sys.argv[1:]
minimum = {"unit": 1, "shell": 12, "android": 3, "ios": 2, "android-real": 1}[kind]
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

# These synthetic screenshots stay on the one-use runner. Count only complete
# PNGs captured for the expected milestones, without printing or exporting them.
if kind in ("android", "ios"):
    temp = Path(os.environ["RUNNER_TEMP"])
    verdict = temp / "first-document"
    if not verdict.is_file() or verdict.read_text() != "pass":
        raise SystemExit(f"Missing or invalid {kind} first document marker")
    print(f"{kind} first document verified")
    directory = temp / "device-shots"
    screens = {
        "01-login", "02-home", "03-customers", "04-customer-detail",
        "05-properties", "06-property-detail", "07-coordinations",
        "08-coordination-detail", "09-billing", "10-billing-landscape",
        "11-photo-picker", "12-after-logout", "20-large-home",
        "21-large-customers", "22-large-properties", "23-large-coordinations",
        "24-large-billing",
    }
    if kind == "android":
        screens.add("13-after-process-kill")
    for label in screens:
        frame = directory / f"{kind}-{label}.png"
        if not frame.is_file() or frame.stat().st_size < 60:
            raise SystemExit(f"Missing {kind} frame")
        with frame.open("rb") as stream:
            if stream.read(16) != b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR":
                raise SystemExit(f"Invalid {kind} frame header")
            stream.seek(-12, 2)
            if stream.read(12) != b"\0\0\0\0IEND\xaeB\x60\x82":
                raise SystemExit(f"Truncated {kind} frame")
    print(f"{kind} temporary frames checked={len(screens)}")
