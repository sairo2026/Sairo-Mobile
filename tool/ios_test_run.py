"""Bound only the current hosted simulator test. Never export Flutter events."""
import json
import os
import subprocess
import sys
from pathlib import Path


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
    with events.open("xb") as out:
        process = subprocess.Popen(
            ["flutter", "test", "--machine", *args], stdout=out, stderr=subprocess.STDOUT
        )
        try:
            code = process.wait(timeout=seconds)
            return code if code >= 0 else 1
        except subprocess.TimeoutExpired:
            process.terminate()
            try:
                process.wait(timeout=20)
            except subprocess.TimeoutExpired:
                pass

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
