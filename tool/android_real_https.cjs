// Serve the unchanged local Next.js/Spring application over HTTPS. Neither
// cookie flags nor request headers are rewritten. Persist only fixed verdicts.
const { createServer } = require("node:https");
const { createServer: plainServer, request } = require("node:http");
const { existsSync, readFileSync, writeFileSync } = require("node:fs");
const { join } = require("node:path");
const assert = require("node:assert/strict");

assert.equal(process.env.RUNNER_ENVIRONMENT, "github-hosted");
assert.equal(process.env.E2E_API_ORIGIN, "http://127.0.0.1:8080");
const work = join(process.env.RUNNER_TEMP, "trial-tls");
const mark = (stage) => writeFileSync(join(work, stage), "pass", { mode: 0o600 });
const tls = {
  key: readFileSync(join(work, "key.pem")),
  cert: readFileSync(join(work, "localhost.pem")),
  minVersion: "TLSv1.2",
};
// Compare only inert first-party markers before any user is present. The
// loopback HTTP control never proxies the web app or accepts a sign-in.
function probe(input, response, label) {
  const path = "/_internal_scope";
  const host = "__Host-TrialScope" + label + "=1";
  const secure = "TrialScope" + label + "=1";
  if (input.url === path && input.method === "GET") {
    response.writeHead(302, {
      "Cache-Control": "no-store",
      "Set-Cookie": [
        host + "; Path=/; Secure; SameSite=Lax; HttpOnly; Max-Age=60",
        secure + "; Path=/; Secure; SameSite=Lax; Max-Age=60",
      ],
      "Location": path + "/result",
    }).end();
    return true;
  }
  if (input.url === path + "/result" && input.method === "GET") {
    const values = (input.headers.cookie || "").split("; ");
    mark(label + "-reached");
    if (values.includes(host)) mark(label + "-host");
    if (values.includes(secure)) mark(label + "-secure");
    response.writeHead(200, {
      "Cache-Control": "no-store", "Content-Type": "text/html",
    }).end("<!doctype html><title>Loopback</title>");
    return true;
  }
  return false;
}
plainServer((input, response) => {
  if (input.headers.host !== "localhost:9446" || !probe(input, response, "http")) {
    response.writeHead(404).end();
  }
}).listen(9446, "127.0.0.1");

let attempts = 0;
const server = createServer(tls, (input, response) => {
  if (input.headers.host !== "localhost:9445" || !/^\/(?!\/)/.test(input.url)) {
    response.writeHead(400).end();
    return;
  }
  if (probe(input, response, "https")) return;
  const path = input.url.split("?")[0];
  // Record only the presence of a write. The isolated app still receives the API response.
  if (input.method !== "GET" && /^\/(?:api\/)?(?:billing|subscriptions|payments)(?:\/|$)/.test(path)) {
    mark("billing-write");
  }
  const login = input.method === "POST" && path === "/api/auth/login";
  const logout = input.method === "POST" && path === "/api/auth/logout";
  if (login) {
    mark("login-request");
    if (++attempts > 1) mark("repeated-login");
  }
  const upstream = request({
    hostname: "127.0.0.1",
    port: 3000,
    path: input.url,
    method: input.method,
    headers: input.headers,
  }, (result) => {
    const ok = result.statusCode >= 200 && result.statusCode < 300;
    if (login && ok) mark("login-response");
    if (logout && ok) mark("logout-response");
    if (ok && input.method === "GET" && path === "/api/subscriptions/launch-promotion") {
      mark("billing-read");
    }
    if (ok && input.method === "GET" && path === "/api/billing/invoices") {
      mark("invoice-read");
    }
    if (path === "/api/offices/current" && input.method === "GET") {
      if (ok && existsSync(join(work, "login-response"))) mark("office-response");
      if (result.statusCode === 401 && existsSync(join(work, "logout-response"))) mark("signed-out");
    }
    response.writeHead(result.statusCode, result.headers);
    result.pipe(response);
  });
  upstream.on("error", () => response.destroy());
  input.on("error", () => upstream.destroy());
  input.pipe(upstream);
});
server.listen(9445, "127.0.0.1");
