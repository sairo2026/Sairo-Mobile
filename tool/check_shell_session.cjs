// A document can unload before BroadcastChannel delivers a queued event.
// Exercise the injected script in isolation, without network, users or app data.
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { runInNewContext } = require("node:vm");

const source = readFileSync("lib/shell/shell_script.dart", "utf8")
  .split("const _source = r'''")[1].split("'''")[0];
const origin = "https://shell.invalid";
function page({ frame = false, trusted = true, webkit = false } = {}) {
  const signals = [];
  const peers = new Set();
  const queue = [];
  class Channel {
    constructor(name) {
      this.name = name;
      peers.add(this);
    }
    postMessage(data) {
      if (!peers.has(this)) throw Error("closed");
      for (const other of peers) {
        if (other !== this && this.name === other.name) {
          queue.push(() => other.onmessage?.({data}));
        }
      }
    }
    close() { peers.delete(this); }
  }
  const bridge = {postMessage: (json) => signals.push(JSON.parse(json))};
  const browser = {
    URL: class extends URL {},
    HTMLAnchorElement: class {click() {}},
    BroadcastChannel: Channel,
    open() {},
    addEventListener() {},
    location: {origin: trusted ? origin : "https://other.invalid"},
    ...(webkit ? {webkit: {messageHandlers: {Bridge: bridge}}} : {Bridge: bridge}),
  };
  browser.top = frame ? {} : browser;
  browser.window = browser;
  runInNewContext("(" + source + ")({v:1, origin:'" + origin + "', bridge:'Bridge',app:{}})", browser);
  return {
    channel: (name = "sairo-session") => new browser.BroadcastChannel(name),
    outside: () => new Channel("sairo-session"),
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
console.log("Shell session checks passed");
