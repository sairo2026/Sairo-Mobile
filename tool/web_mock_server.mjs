// CI에서만 쓰는 모의 서버. Sairo-FE 저장소의 모의 응답(src/mocks)을 그대로 불러 HTTP로 내보낸다.
//
// 웹의 기본 모의 모드는 서비스 워커로 동작하는데 iOS WKWebView에는 서비스 워커가 없다.
// 그래서 웹은 운영과 같은 설정(모의 코드 제외)으로 빌드하고, /api 요청만 이 서버로 보낸다.
//
// Sairo-FE 폴더에 복사해 그 폴더에서 실행한다: node .app-mock.mjs
// 합성 자료만 있고 외부로 연결하지 않는다.
import { spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join, resolve } from "node:path";
import { getResponse } from "msw";
import { createServer as createVite } from "vite";

const PORT = 8080;
const WEB_ORIGIN = "http://localhost:3000";
const SESSION_COOKIE = "app_test_session";
const SHOT_DIR = process.env.SHOT_DIR;
const DEVICE = process.env.DEVICE_KIND;

const vite = await createVite({
  root: process.cwd(),
  configFile: false,
  appType: "custom",
  logLevel: "warn",
  server: { middlewareMode: true, hmr: false, ws: false, watch: null },
  optimizeDeps: { noDiscovery: true },
  resolve: { alias: { "@": resolve("src") } },
});
const { handlers } = await vite.ssrLoadModule("/src/mocks/handlers/index.ts");
const auth = await vite.ssrLoadModule("/src/mocks/handlers/auth.ts");
const { applyDemoSeed } = await vite.ssrLoadModule("/src/mocks/demo/apply.ts");
applyDemoSeed({ storedRole: "OWNER" });
// 시연 자료는 대표 기준으로 채우지만 로그인 상태의 역할은 바꾸지 않아 여기서 맞춘다.
const owner = { ...auth.MOCK_ACTIVE_CONTEXT, role: "OWNER" };

/** 로그인한 세션. 웹의 모의 응답에는 쿠키가 없어 여기서 확인한다. */
let session = null;
let context = null;

async function readBody(request) {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  return Buffer.concat(chunks);
}

async function answerApi(request, response) {
  const url = new URL(request.url, WEB_ORIGIN);
  const body = await readBody(request);
  const cookies = request.headers.cookie ?? "";
  const signedIn = session !== null && cookies.includes(`${SESSION_COOKIE}=${session}`);
  const headers = new Headers();
  for (const [name, value] of Object.entries(request.headers)) {
    if (typeof value === "string" && name !== "content-length" && name !== "host") {
      headers.set(name, value);
    }
  }
  auth.setMockAuthContext(signedIn ? context : null);
  const hasBody = request.method !== "GET" && request.method !== "HEAD" && body.length > 0;
  let mocked = await getResponse(
    handlers,
    new Request(url, { method: request.method, headers, body: hasBody ? body : undefined }),
    { baseUrl: WEB_ORIGIN },
  );
  if (signedIn) context = auth.getMockAuthContext();
  const setCookies = ["XSRF-TOKEN=app-test; Path=/; SameSite=Lax"];
  if (url.pathname === "/api/auth/login" && mocked?.ok) {
    session = randomUUID();
    context = owner;
    mocked = Response.json({ ...(await mocked.json()), role: owner.role, officeId: owner.officeId });
    setCookies.push(`${SESSION_COOKIE}=${session}; Path=/; HttpOnly; SameSite=Lax; Max-Age=86400`);
  }
  if (url.pathname === "/api/auth/logout") {
    session = null;
    context = null;
  }
  if (!mocked) {
    console.log(`UNHANDLED ${request.method} ${url.pathname}`);
    mocked = Response.json({ code: "RESOURCE_NOT_FOUND", message: "모의 응답이 없습니다." }, { status: 404 });
  }
  console.log(`${mocked.status} ${request.method} ${url.pathname}${signedIn ? "" : " (signed out)"}`);
  const sent = Object.fromEntries(mocked.headers);
  delete sent["content-length"];
  response.writeHead(mocked.status, { ...sent, "set-cookie": setCookies, "cache-control": "no-store" });
  response.end(Buffer.from(await mocked.arrayBuffer()));
}

// ---- 시험 기기 조작 ----

function run(command, args) {
  const result = spawnSync(command, args, { maxBuffer: 64 * 1024 * 1024, timeout: 30_000 });
  if (result.status !== 0) {
    throw new Error(`${command} ${args[0]}: ${result.stderr ?? result.error}`);
  }
  return result.stdout;
}
const adb = (...args) => run(join(process.env.ANDROID_HOME, "platform-tools", "adb"), args);
const number = (url, name) => {
  const value = Number(url.searchParams.get(name));
  if (!Number.isFinite(value) || value < 0 || value > 10_000) throw new Error(`bad ${name}`);
  return String(value);
};

/** 웹 화면이 알려 준 누를 자리(CSS 픽셀). */
let point = null;
/** 마지막으로 누른 뒤 웹 화면이 실제로 받은 터치. */
let touch = "";
let reported = "";

function control(url) {
  switch (url.pathname) {
    case "/device/shot": {
      const name = url.searchParams.get("name") ?? "";
      if (!/^[a-z0-9-]{1,60}$/.test(name)) throw new Error("bad name");
      mkdirSync(SHOT_DIR, { recursive: true });
      const file = join(SHOT_DIR, `${DEVICE}-${name}.png`);
      if (DEVICE === "android") writeFileSync(file, adb("exec-out", "screencap", "-p"));
      else run("xcrun", ["simctl", "io", process.env.SIM_UDID, "screenshot", file]);
      return "ok";
    }
    case "/device/tap":
      adb("shell", "input", "tap", number(url, "x"), number(url, "y"));
      return "ok";
    case "/device/tap-point": {
      const target = point;
      point = null;
      if (!target) return null;
      const ratio = Number(number(url, "ratio"));
      const x = Math.round(target.x * ratio);
      const y = Math.round(target.y * ratio) + Number(number(url, "top"));
      const detail = JSON.stringify({ tap: [x, y], ratio, ...target });
      console.log(`TAP ${detail}`);
      if (!target.hit) throw new Error(`다른 요소가 가리고 있습니다 ${detail}`);
      touch = "";
      adb("shell", "input", "tap", String(x), String(y));
      return detail;
    }
    case "/device/reported":
      return reported;
    case "/device/touched":
      return touch;
    case "/device/back":
      adb("shell", "input", "keyevent", "4");
      return "ok";
    case "/device/kill-web": {
      // 메모리가 부족할 때처럼 웹 화면 프로세스만 끝낸다. 에뮬레이터 이미지의 su로만 된다.
      const before = adb("shell", "ps -A -o PID,NAME | grep sandboxed_process").toString();
      adb("shell", "su 0 pkill -9 -f 'sandboxed_[p]rocess'");
      console.log(`killed ${before.trim()}`);
      return "ok";
    }
    case "/device/focus": {
      const text = adb("shell", "dumpsys", "window").toString();
      return /mCurrentFocus=.*/.exec(text)?.[0] ?? "";
    }
    case "/device/font":
      if (DEVICE === "android") {
        adb("shell", "settings", "put", "system", "font_scale", number(url, "scale"));
      } else {
        const size = Number(number(url, "scale")) > 1 ? "accessibility-extra-extra-extra-large" : "large";
        run("xcrun", ["simctl", "ui", process.env.SIM_UDID, "content_size", size]);
      }
      return "ok";
    default:
      throw new Error("unknown");
  }
}

createServer(async (request, response) => {
  const url = new URL(request.url, WEB_ORIGIN);
  try {
    if (url.pathname === "/api/__report") {
      reported = (await readBody(request)).toString().slice(0, 4000);
      console.log(`REPORT ${reported}`);
      response.writeHead(204).end();
    } else if (url.pathname === "/api/__point") {
      point = JSON.parse((await readBody(request)).toString());
      response.writeHead(204).end();
    } else if (url.pathname === "/api/__touch") {
      touch = (await readBody(request)).toString().slice(0, 500);
      console.log(`TOUCH ${touch}`);
      response.writeHead(204).end();
    } else if (url.pathname.startsWith("/device/") && DEVICE) {
      // 화면이 자리를 알려 주는 요청과 순서가 바뀔 수 있어 잠시 기다린다.
      let answer = control(url);
      for (let i = 0; answer === null && i < 20; i += 1) {
        await new Promise((done) => setTimeout(done, 100));
        answer = control(url);
      }
      if (answer === null) throw new Error("누를 자리를 받지 못했습니다");
      response.end(answer);
    } else {
      await answerApi(request, response);
    }
  } catch (error) {
    console.log(`ERROR ${url.pathname} ${error.stack}`);
    if (!response.headersSent) response.writeHead(500);
    response.end(String(error.message));
  }
}).listen(PORT, () => console.log(`mock api ready on ${PORT}`));
