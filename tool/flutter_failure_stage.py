"""Name the stage of a failed Flutter run using fixed labels only.

The raw output can contain synthetic accounts and device details, so nothing
from it is printed except Android's own install error constants and counts.
When no test body ever started, the tool's own load error is also printed with
addresses, paths, quoted values and numbers removed. The app has not run yet at
that point, so the message cannot hold anything from a signed-in page.
A wait that ran out is named only when its label is written in the test source,
together with the app's own phase and failure names.
"""
import json
import re
import sys
from pathlib import Path

STAGES = (
    ("download", r"Could not (?:GET|HEAD|resolve|download)\b|Received status code [45]\d\d"),
    ("source", r"Unresolved reference|\.dart:\d+:\d+: Error:"),
    ("resources", r"No space left on device|OutOfMemoryError|Gradle build daemon disappeared"),
    ("build", r"Gradle task assemble\w+ failed|BUILD FAILED|Gradle build failed|Compilation failed"),
    ("install", r"INSTALL_(?:PARSE_)?FAILED_|ADB exited with exit code|Error: Failed to install|Install(?:ing)? .{0,80}(?:failed|timed out)"),
    ("launch", r"Error (?:starting|launching) application|Unable to (?:launch|start) the app|Activity class .{0,120}does not exist"),
    ("attach", r"Error waiting for a debug connection|[Ll]og reader (?:stopped|failed)|(?:Unable|Failed) to connect to the (?:VM|Dart)|WebSocketChannelException|The Dart VM Service was not discovered"),
    ("device", r"device (?:'[^']{0,40}' )?(?:not found|offline)|No (?:supported )?devices? (?:found|connected)|Lost connection to device"),
    ("timeout", r"TimeoutException|Test timed out"),
)


def scrub(text):
    text = re.sub(r"\x1b\[[0-9;]*m", "", text)
    # A Dart class name says which tool step broke and cannot hold an account or device value.
    text = re.sub(r"Instance of '(_?[A-Z][A-Za-z]{2,60})'", r"Instance of \1", text)
    text = re.sub(r"\b\w+://\S+|\S*[/\\\\@]\S*", "<path>", text)
    text = re.sub(r"\"[^\"]*\"|'[^']*'", "<value>", text)
    text = re.sub(r"\b[0-9a-fA-F]{8,}\b|\d+", "#", text)
    return re.sub(r"[^A-Za-z#<>.,:()_ -]+", " ", text).strip()[:160]


WAIT = re.compile(
    r"시간 안에 확인하지 못했습니다: (.{1,80}?) \(failure=(null|LoadFailure\.[a-zA-Z]{1,30})"
    r"(?:, phase=(ShellPhase\.[a-zA-Z]{1,30}))?"
    r"(?:, web=(idle|running|done|failed), files=(idle|running|done|failed))?"
)


def waits(text, sources):
    for label, failure, phase, web, files in WAIT.findall(text):
        if f"'{label}'" in sources:
            cleanup = f", web={web}, files={files}" if web else ""
            yield f"Wait ran out: {label} (failure={failure}, phase={phase or 'unknown'}{cleanup})"


def describe(lines, sources=""):
    started = finished = 0
    loading = set()
    notes = []
    stages = set()
    codes = set()
    expired = {}
    kinds = {}
    for line in lines:
        if line.startswith("{"):
            try:
                event = json.loads(line)
            except ValueError:
                event = None
            if isinstance(event, dict):
                if event.get("type") == "testStart":
                    name = str((event.get("test") or {}).get("name", ""))
                    if name.startswith("loading "):
                        loading.add(event["test"].get("id"))
                    else:
                        started += 1
                elif event.get("type") == "error":
                    if event.get("testID") in loading:
                        notes.extend(str(event.get("error", "")).splitlines())
                    expired.update(dict.fromkeys(waits(str(event.get("error", "")), sources)))
                    # Only the class name that opens the error, never its message.
                    kind = re.match(r"([A-Z][A-Za-z]{2,40}(?:Exception|Error|Failure))\b", str(event.get("error", "")))
                    if kind:
                        kinds[kind[1]] = None
                elif event.get("type") == "print":
                    expired.update(dict.fromkeys(waits(str(event.get("message", "")), sources)))
                elif event.get("type") == "testDone" and not event.get("hidden"):
                    finished += 1
        elif re.search(r"error|exception|fail|unable|what went wrong", line, re.I):
            notes.append(line)
        stages.update(name for name, pattern in STAGES if re.search(pattern, line))
        codes.update(re.findall(r"INSTALL_(?:PARSE_)?FAILED_[A-Z_]{3,50}", line))
    found = [name for name, _ in STAGES if name in stages] or ["unclassified"]
    summary = " ".join(
        ["Failure stage:", *found, f"(tests started={started}, finished={finished})", *sorted(codes)[:3]]
    )
    summary = "\n".join([summary, *(f"Error type: {kind}" for kind in list(kinds)[:3]), *list(expired)[:6]])
    if started:
        return summary
    shown = list(dict.fromkeys(filter(None, map(scrub, notes))))[:8]
    return "\n".join([summary, *(f"Load note: {note}" for note in shown)])


if __name__ == "__main__":
    tests = "\n".join(p.read_text(encoding="utf-8") for p in sorted(Path("integration_test").glob("*.dart")))
    with Path(sys.argv[1]).open(encoding="utf-8", errors="replace") as stream:
        print(describe(stream, tests))
