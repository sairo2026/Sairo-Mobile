// A document can unload before BroadcastChannel delivers a queued event.
// Exercise the injected script in isolation, without network, users or app data.
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { runInNewContext } = require("node:vm");

const source = readFileSync("lib/shell/shell_script.dart", "utf8")
  .split("const _source = r'''")[1].split("'''")[0];
const origin = "https://shell.invalid";
function page({
  frame = false, trusted = true, webkit = false, channel = "ready", storage = "ready",
} = {}) {
  const signals = [];
  const peers = new Set();
  const queue = [];
  class Storage {
    setItem(key, value) {
      if (storage === "blocked") throw Error("write unavailable");
      this.lastKey = key;
      this.lastValue = value;
    }
    getItem() { return null; }
  }
  const listeners = {};
  class Channel {
    constructor(name) {
      if (channel === "blocked") throw Error("unavailable");
      this.name = name;
      peers.add(this);
    }
    postMessage(data) {
      if (!peers.has(this) || channel === "reject") throw Error("closed");
      for (const other of peers) {
        if (other !== this && this.name === other.name) {
          queue.push(() => other.onmessage?.({ data, isTrusted: true }));
        }
      }
    }
    close() { peers.delete(this); }
  }
  const bridge = {postMessage: (json) => signals.push(JSON.parse(json))};
  const browser = {
    URL: class extends URL {},
    HTMLAnchorElement: class {click() {}},
    BroadcastChannel: channel === "missing" ? undefined : Channel,
    Storage,
    localStorage: new Storage(),
    sessionStorage: new Storage(),
    open() {},
    addEventListener(key, listener) { listeners[key] = listener; },
    location: {origin: trusted ? origin : "https://other.invalid"},
    ...(webkit ? {webkit: {messageHandlers: {Bridge: bridge}}} : {Bridge: bridge}),
  };
  if (storage === "missing") {
    Object.defineProperty(browser, "localStorage", { get() { throw Error("not available"); } });
  }
  browser.top = frame ? {} : browser;
  browser.window = browser;
  runInNewContext("(" + source + ")({v:1, origin:'" + origin + "', bridge:'Bridge',app:{}})", browser);
  return {
    channel: (name = "sairo-session") => new browser.BroadcastChannel(name),
    outside: () => new Channel("sairo-session"),
    browser,
    remoteStorage: (value, attributes = {}) => listeners.storage?.({
      isTrusted: true, key: "sairo:session-change", url: origin + "/home",
      storageArea: browser.localStorage, newValue: value, ...attributes,
    }),
    confirmations: () => signals.filter(item => item.name === "session.confirmed"),
    expirations: () => signals.filter(item => item.name === "session.expired"),
    messages: () => signals.filter(item => item.name === "session"),
    flush: () => queue.splice(0).forEach(deliver => deliver()),
  };
}

const logout = {type:"signed-out",scope:"member",source:"tab",at:1};
for (const webkit of [true, false]) {
  const tab = page({webkit});
  const sender = tab.channel();
  sender.postMessage(logout);
  sender.close();
  // No queued event has run. A synchronous message must already be en route.
  assert.equal(tab.messages().length, 1);
  tab.flush();
  assert.deepEqual(tab.messages(), [{name:"session",v:1,args:{type:"signed-out"}}]);
  assert.throws(() => sender.postMessage(logout));
  const other = page({webkit});
  other.outside().postMessage({type:"signed-in",scope:"member"});
  other.flush();
  other.outside().postMessage(logout);
  other.flush();
  assert.deepEqual(other.messages().map(m => m.args.type), ["signed-in", "signed-out"]);
  for (const opts of [{}, {frame:true}, {trusted:false}]) {
    const isolated = page({...opts, webkit});
    isolated.channel("unrelated").postMessage(logout);
    isolated.channel().postMessage({...logout, scope:"operator"});
    isolated.channel().postMessage({type:"signed-out"});
    if (opts.frame || opts.trusted === false) isolated.channel().postMessage(logout);
    isolated.flush();
    assert.equal(isolated.messages().length, 0);
  }
}
const key = "sairo:session-change";
const login = { ...logout, type: "signed-in" };
const send = (tab, event) => tab.browser.localStorage.setItem(key, JSON.stringify(event));
async function checkFallback(webkit) {
  const expiry = page({ webkit, channel: "missing" });
  const api = expiry.browser.__sairoShell;
  assert.equal(api.sessionExpired("invalid"), false);
  assert.equal(api.sessionExpired.call({}), false);
  assert.equal(api.sessionExpired(), true);
  assert.deepEqual(expiry.messages(), []);
  assert.deepEqual(expiry.expirations(), [{ name: "session.expired", v: 1, args: {} }]);
  for (const channel of ["missing", "blocked", "reject"]) {
    const tab = page({ webkit, channel });
    const shell = tab.browser.__sairoShell;
    assert(Object.isFrozen(shell));
    assert.equal(shell.sessionChanged("operator"), false);
    assert.equal(shell.sessionChanged(login), false);
    assert.equal(shell.sessionChanged("signed-in", "extra"), false);
    assert.equal(shell.sessionChanged.call({}, "signed-out"), false);
    if (channel === "reject") assert.throws(() => tab.channel().postMessage(login));
    assert.equal(tab.messages().length, 0);
    assert.equal(shell.sessionChanged("signed-in"), true);
    send(tab, login);
    assert.deepEqual(tab.messages(), [{ name: "session", v: 1, args: { type: "signed-in" } }]);
    // A separate future login is not a duplicate of a completed login.
    await Promise.resolve();
    shell.sessionChanged("signed-in");
    assert.equal(tab.messages().length, 2);
    shell.sessionChanged("signed-out");
    send(tab, logout);
    tab.flush();
    assert.deepEqual(tab.messages().map(m => m.args.type), ["signed-in", "signed-in", "signed-out"]);
  }
  assert.equal(api.sessionConfirmed("invalid"), false);
  assert.equal(api.sessionConfirmed.call({}), false);
  assert.equal(api.sessionConfirmed(), true);
  assert.deepEqual(expiry.confirmations(), [{ name: "session.confirmed", v: 1, args: {} }]);
  const secondary = key + ":storage-only";
  for (const channel of ["ready", "missing", "blocked", "reject"]) {
    const tab = page({ webkit, channel });
    const listening = channel === "ready" || channel === "reject";
    const data = JSON.stringify(login);
    tab.remoteStorage(data, { key: secondary, isTrusted: false });
    tab.remoteStorage(data, { key: secondary, url: "https://other.invalid/" });
    tab.remoteStorage(data, { key: secondary, storageArea: tab.browser.sessionStorage });
    tab.remoteStorage(JSON.stringify({ ...login, scope: "operator" }), { key: secondary });
    assert.equal(tab.messages().length, 0);
    // Only a receiver that could not establish a channel uses the secondary write.
    tab.remoteStorage(data, { key: secondary });
    assert.equal(tab.messages().length, listening ? 0 : 1);
    if (channel === "ready") {
      tab.outside().postMessage(login);
      tab.flush();
      assert.equal(tab.messages().length, 1);
    }
    if (channel !== "reject") {
      tab.remoteStorage(JSON.stringify(logout), { key: secondary });
      if (listening) tab.outside().postMessage(logout);
      tab.flush();
      assert.deepEqual(tab.messages().map(m => m.args.type), ["signed-in", "signed-out"]);
    }
    // The local sender may work after an earlier receiver construction failure.
    const localTab = page({ webkit, channel });
    localTab.browser.localStorage.setItem(secondary, data);
    assert.equal(localTab.messages().length, listening ? 0 : 1);
  }
  const old = page({ webkit, channel: "missing" });
  const local = old.browser.localStorage;
  const data = JSON.stringify(login);
  const other = old.browser.sessionStorage;
  other.setItem(key, data);
  local.setItem("unrelated", data);
  local.setItem(key, "{");
  local.setItem(key, "x".repeat(513));
  send(old, { ...login, scope: "operator" });
  send(old, { ...login, at: 0 });
  send(old, { ...login, source: "" });
  send(old, { ...login, extra: true });
  send(old, { ...login, type: "unknown" });
  old.remoteStorage(data, { isTrusted: false });
  old.remoteStorage(data, { storageArea: other });
  old.remoteStorage(data, { url: "https://other.invalid/login" });
  old.remoteStorage(data, { key: "another" });
  old.remoteStorage(null);
  assert.equal(old.messages().length, 0);
  send(old, login);
  assert.equal(local.lastValue, data);
  assert.equal(local.lastKey, key);
  assert.equal(old.messages().length, 1);
  old.browser.__sairoShell.sessionChanged("signed-in");
  assert.equal(old.messages().length, 1);
  old.remoteStorage(JSON.stringify(logout));
  assert.deepEqual(old.messages().map(m => m.args.type), ["signed-in", "signed-out"]);
  const priorLogout = page({ webkit, channel: "missing" });
  send(priorLogout, logout);
  assert.equal(priorLogout.messages()[0].args.type, "signed-out");
  for (const opts of [{ frame: true }, { trusted: false }]) {
    const untrusted = page({ ...opts, webkit, channel: "missing" });
    assert.equal(untrusted.browser.__sairoShell, undefined);
    send(untrusted, login);
    assert.equal(untrusted.messages().length, 0);
  }
  for (const storage of ["blocked", "missing"]) {
    const denied = page({ webkit, channel: "missing", storage });
    assert.throws(() => send(denied, login));
    denied.browser.__sairoShell.sessionChanged("signed-out");
    assert.equal(denied.messages()[0].args.type, "signed-out");
  }
}
Promise.all([checkFallback(true), checkFallback(false)])
  .then(() => console.log("Shell session checks passed"))
  .catch(() => { console.error("Session fallback check failed"); process.exitCode = 1; });
