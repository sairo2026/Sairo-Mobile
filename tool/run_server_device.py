"""Serve one synthetic fixture exclusively on the disposable CI runner."""
import http.server
import json
import os
from pathlib import Path
import re
import subprocess
import threading

if (
    os.getenv("GITHUB_ACTIONS") != "true"
    or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted"
    or os.getenv("E2E_API_ORIGIN") != "http://127.0.0.1:8080"
    or os.getenv("E2E_DB_NAME") != "sairo_launch_e2e"
    or os.getenv("NEXT_PUBLIC_API_MOCKING") != "disabled"
):
    raise RuntimeError("requires disposable services")

path = Path(os.environ["E2E_JOURNEY_WORLD"]).resolve(strict=True)
if not path.is_relative_to(Path(os.environ["RUNNER_TEMP"]).resolve()):
    raise RuntimeError("fixture not in runner temp")
world = json.loads(path.read_text())
sample = Path("frontend/e2e-real/support/flows.ts").read_text()
password = re.search(r'export const PASSWORD = ("[^"]+");', sample)
if not password:
    raise RuntimeError("missing synthetic fixture")

body = json.dumps({
    "OWNER": world["a"]["owner"]["email"],
    "DEPUTY": world["deputy"]["email"],
    "office": world["a"]["officeId"],
    "sample": json.loads(password[1]),
}).encode()


class Once(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path != "/fixture" or self.headers.get("Origin"):
            self.send_error(403)
            return
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


device = "emulator-5554"
with http.server.HTTPServer(("127.0.0.1", 8081), Once) as server:
    for address in ("tcp:8081", "tcp:3000"):
        subprocess.run(["adb", "-s", device, "reverse", address, address], check=True)
    threading.Thread(target=server.handle_request, daemon=True).start()
    result = subprocess.run([
        "flutter", "test", "--no-pub", "-r", "expanded", "--flavor", "internal",
        "-d", device, "integration_test/server_session_test.dart",
    ])
    raise SystemExit(result.returncode)
