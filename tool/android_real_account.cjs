// Supply a single disposable test member to the emulator over a local socket.
// Neither a session nor a verification token is copied from Chromium.
const { createRequire } = require("node:module");
const { readFileSync } = require("node:fs");
const { createServer } = require("node:net");
const { join } = require("node:path");
const { pathToFileURL } = require("node:url");
const assert = require("node:assert/strict");

async function run() {
  assert.equal(process.env.RUNNER_ENVIRONMENT, "github-hosted");
  assert.equal(process.env.E2E_API_ORIGIN, "http://127.0.0.1:8080");
  const office = JSON.parse(readFileSync(process.env.E2E_JOURNEY_WORLD, "utf8")).a;
  const { email } = office.owner;
  assert(/^e2e\+\d+@example\.com$/.test(email));
  assert(Number.isSafeInteger(office.officeId) && office.officeId > 0);

  const resolve = createRequire(join(process.cwd(), "package.json")).resolve;
  const vite = await import(pathToFileURL(resolve("vite")).href);
  const loader = await vite.createServer({
    root: process.cwd(),
    configFile: false,
    appType: "custom",
    server: { middlewareMode: true, hmr: false, ws: false, watch: null },
    optimizeDeps: { noDiscovery: true },
  });
  const { PASSWORD } = await loader.ssrLoadModule("/e2e-real/support/flows.ts");
  await loader.close();
  assert(typeof PASSWORD === "string" && PASSWORD.length > 0);

  let sent = false;
  const timer = setTimeout(() => process.exit(1), 480_000);
  const endpoint = createServer((client) => {
    client.setTimeout(3000, () => client.destroy());
    let line = "";
    client.on("data", (bytes) => {
      line += bytes.toString("ascii");
      if (sent || !"android-internal\n".startsWith(line)) return client.destroy();
      if (line !== "android-internal\n") return;
      sent = true;
      endpoint.close();
      client.end(JSON.stringify({ email, password: PASSWORD, officeId: office.officeId }));
    });
  });
  endpoint.on("close", () => clearTimeout(timer));
  endpoint.listen(9321, "127.0.0.1", () => console.log("ready"));
}

run().catch(() => {
  console.error("No isolated trial account");
  process.exit(1);
});
