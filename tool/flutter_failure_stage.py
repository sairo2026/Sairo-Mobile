"""Name the stage of a failed Flutter run using fixed labels only.

The raw output can contain synthetic accounts and device details, so nothing
from it is printed except Android's own install error constants and counts.
"""
import json
import re
import sys
from pathlib import Path

STAGES = (
    ("build", r"Gradle task assemble\w+ failed|BUILD FAILED|Gradle build failed|Compilation failed"),
    ("install", r"INSTALL_(?:PARSE_)?FAILED_|ADB exited with exit code|Error: Failed to install|Install(?:ing)? .{0,80}(?:failed|timed out)"),
    ("launch", r"Error (?:starting|launching) application|Unable to (?:launch|start) the app|Activity class .{0,120}does not exist"),
    ("attach", r"Error waiting for a debug connection|[Ll]og reader (?:stopped|failed)|(?:Unable|Failed) to connect to the (?:VM|Dart)|WebSocketChannelException|The Dart VM Service was not discovered"),
    ("device", r"device (?:'[^']{0,40}' )?(?:not found|offline)|No (?:supported )?devices? (?:found|connected)|Lost connection to device"),
    ("timeout", r"TimeoutException|Test timed out"),
)


def describe(lines):
    started = finished = 0
    stages = set()
    codes = set()
    for line in lines:
        if line.startswith("{"):
            try:
                event = json.loads(line)
            except ValueError:
                event = None
            if isinstance(event, dict):
                if event.get("type") == "testStart":
                    name = str((event.get("test") or {}).get("name", ""))
                    started += not name.startswith("loading ")
                elif event.get("type") == "testDone" and not event.get("hidden"):
                    finished += 1
        stages.update(name for name, pattern in STAGES if re.search(pattern, line))
        codes.update(re.findall(r"INSTALL_(?:PARSE_)?FAILED_[A-Z_]{3,50}", line))
    found = [name for name, _ in STAGES if name in stages] or ["unclassified"]
    return " ".join(
        ["Failure stage:", *found, f"(tests started={started}, finished={finished})", *sorted(codes)[:3]]
    )


if __name__ == "__main__":
    with Path(sys.argv[1]).open(encoding="utf-8", errors="replace") as stream:
        print(describe(stream))
