"""Bound only the current hosted simulator test. Never export Flutter events."""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

LAUNCH_SECONDS = 600
STALLED = object()
# Fixed labels only. Command lines can hold paths and addresses.
LAUNCH_STEPS = (
    ("xcodebuild", "compiling"),
    ("simctl install", "installing"),
    ("simctl launch", "launching"),
    ("simctl", "simulator control"),
)


def stage():
    listed = subprocess.run(["ps", "-axo", "command"], capture_output=True, text=True, check=False).stdout
    return next((label for text, label in LAUNCH_STEPS if text in listed), "waiting for the app to connect")


def any_test_started(events):
    with events.open(encoding="utf-8", errors="replace") as stream:
        for raw in stream:
            if '"type":"testStart"' not in raw:
                continue
            try:
                name = json.loads(raw)["test"]["name"]
            except (ValueError, KeyError, TypeError):
                return True
            if not str(name).startswith("loading "):
                return True
    return False


def wait(process, events, deadline, launch_seconds):
    """Return the exit code, STALLED when no test began in time, or None at the deadline."""
    launch_deadline = time.monotonic() + launch_seconds if launch_seconds else None
    while time.monotonic() < deadline:
        try:
            return process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass
        if launch_deadline and any_test_started(events):
            launch_deadline = None
        if launch_deadline and time.monotonic() > launch_deadline:
            return STALLED
    return None


def stop(process):
    process.terminate()
    try:
        process.wait(timeout=20)
    except subprocess.TimeoutExpired:
        process.kill()


def run(kind, args):
    seconds = {"shell": 1500, "ios": 1800}[kind]
    if (
        os.getenv("RUNNER_ENVIRONMENT") != "github-hosted"
        or os.getenv("RUNNER_OS") != "macOS"
        or not os.getenv("SIM_UDID")
        or args[1:5] != ["--flavor", "internal", "-d", os.environ["SIM_UDID"]]
        or args[0] != f"integration_test/{'shell' if kind == 'shell' else 'web_app'}_test.dart"
    ):
        raise SystemExit("Unexpected simulator target")
    events = Path(os.environ["RUNNER_TEMP"]) / f"{kind}-events.jsonl"
    deadline = time.monotonic() + seconds
    for attempt in (1, 2):
        with events.open("xb") as out:
            process = subprocess.Popen(
                ["flutter", "test", "--machine", *args], stdout=out, stderr=subprocess.STDOUT
            )
            code = wait(process, events, deadline, LAUNCH_SECONDS if attempt == 1 else None)
        if code != STALLED:
            break
        # Nothing has been checked yet, so this only repeats the launch. Once a
        # test has started, a stall or a failure is always reported as it is.
        print(f"iOS {kind} launch stalled before any test, during: {stage()}")
        stop(process)
        subprocess.run(
            ["xcrun", "simctl", "terminate", os.environ["SIM_UDID"], "agency.sairo.sairoMobile.internal"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60, check=False,
        )
        events.rename(events.with_name(f"{kind}-stalled-events.jsonl"))
    if code is not None:
        return code if code >= 0 else 1
    stop(process)

    # Never mark a timed-out process successful, even if some checks passed.
    complete = set()
    with events.open(encoding="utf-8", errors="replace") as stream:
        for raw in stream:
            if not raw.startswith("{"):
                continue
            try:
                row = json.loads(raw)
            except ValueError:
                continue
            if isinstance(row, dict) and row.get("type") == "testDone" and not row.get("hidden"):
                if isinstance(row.get("testID"), int):
                    complete.add(row["testID"])
    print(f"Timed out in iOS {kind} checks, tests ended={len(complete)}")
    return 124


if __name__ == "__main__":
    sys.exit(run(sys.argv[1], sys.argv[2:]))
