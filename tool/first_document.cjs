// Inspect only the first WebView document on the loopback web server.
// Keep a single verdict, never request URLs, headers or account data.
const { subscribe } = require("node:diagnostics_channel");
const { writeFileSync } = require("node:fs");
const { join } = require("node:path");

const { DEVICE_KIND, RUNNER_TEMP } = process.env;
if (DEVICE_KIND === "android" || DEVICE_KIND === "ios") {
  let observed = false;
  subscribe("http.server.request.start", ({ request }) => {
    if (observed || request.socket.localPort !== 3000 || request.method !== "GET") return;
    if (!request.headers.accept?.includes("text/html")) return;
    observed = true;
    const suffix = / SairoApp\/[0-9][^ ]* \((android|ios); shell\/1\)$/;
    const platform = suffix.exec(request.headers["user-agent"] ?? "")?.[1];
    try {
      writeFileSync(join(RUNNER_TEMP, "first-document"), platform === DEVICE_KIND ? "pass" : "fail", {
        flag: "wx",
        mode: 0o600,
      });
    } catch (error) {
      // Multiple server processes must never replace the first verdict.
      if (error.code !== "EEXIST") throw error;
    }
  });
}
