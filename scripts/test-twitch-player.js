#!/usr/bin/env node
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const html = fs.readFileSync(path.join(__dirname, "..", "player", "index.html"), "utf8");
const scripts = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script\s*>/gi)];
assert.ok(scripts.length, "player/index.html must contain its runtime script");
const source = scripts[scripts.length - 1][1];

function createHarness(search = "?channel=test_channel&generation=17", width = 375, height = 260) {
  let nextTimer = 1;
  let now = 0;
  const timers = new Map();
  const messages = [];
  const scriptNodes = [];
  const iframeNodes = [];
  let playerInstance = null;

  function setTimer(callback, delay) {
    const id = nextTimer++;
    timers.set(id, { callback, due: now + Number(delay || 0) });
    return id;
  }
  function clearTimer(id) { timers.delete(id); }
  function advance(ms) {
    const target = now + ms;
    while (true) {
      let selectedId = null;
      let selected = null;
      for (const [id, timer] of timers) {
        if (timer.due <= target && (!selected || timer.due < selected.due)) {
          selectedId = id;
          selected = timer;
        }
      }
      if (!selected) break;
      now = selected.due;
      timers.delete(selectedId);
      selected.callback();
    }
    now = target;
  }

  const root = {
    style: {},
    children: [],
    appendChild(node) {
      node.parentNode = this;
      this.children.push(node);
      if (node.tagName === "IFRAME") iframeNodes.push(node);
      return node;
    },
    removeChild(node) {
      this.children = this.children.filter(child => child !== node);
      node.parentNode = null;
      return node;
    },
    querySelector(selector) {
      return selector === "iframe" || selector === "#twin-player iframe"
        ? this.children.find(child => child.tagName === "IFRAME") || null
        : null;
    },
    set innerHTML(value) {
      this.children.forEach(child => { child.parentNode = null; });
      this.children = [];
      this._innerHTML = value;
    },
    get innerHTML() { return this._innerHTML || ""; }
  };

  const head = {
    appendChild(node) {
      node.parentNode = this;
      scriptNodes.push(node);
      return node;
    },
    removeChild(node) {
      // Keep scriptNodes as an append-only history so retry counts remain observable.
      node.parentNode = null;
      return node;
    }
  };

  const document = {
    documentElement: { clientWidth: width, clientHeight: height },
    head,
    getElementById(id) { return id === "twin-player" ? root : null; },
    querySelector(selector) { return root.querySelector(selector); },
    createElement(tag) {
      return {
        tagName: String(tag).toUpperCase(),
        style: {},
        attributes: {},
        setAttribute(name, value) { this.attributes[name] = value; },
        parentNode: null,
        src: ""
      };
    }
  };

  class FakeMutationObserver {
    constructor(callback) { this.callback = callback; }
    observe() {}
    disconnect() {}
  }
  class FakeIntersectionObserver {
    constructor(callback) { this.callback = callback; }
    observe() {}
    disconnect() {}
  }

  function FakePlayer(elementID, options) {
    this.elementID = elementID;
    this.options = options;
    this.listeners = {};
    this.addEventListener = (name, callback) => {
      (this.listeners[name] ||= []).push(callback);
    };
    this.emit = name => (this.listeners[name] || []).forEach(callback => callback());
    this.getChannel = () => options.channel || null;
    this.isPaused = () => true;
    this.getDuration = () => 0;
    this.getCurrentTime = () => 0;
    this.getQualities = () => [];
    this.getQuality = () => "";
    const iframe = document.createElement("iframe");
    root.appendChild(iframe);
  }
  FakePlayer.READY = "READY";
  FakePlayer.PLAY = "PLAY";
  FakePlayer.PLAYING = "PLAYING";
  FakePlayer.PAUSE = "PAUSE";
  FakePlayer.ENDED = "ENDED";
  FakePlayer.OFFLINE = "OFFLINE";
  FakePlayer.ONLINE = "ONLINE";
  FakePlayer.PLAYBACK_BLOCKED = "PLAYBACK_BLOCKED";
  FakePlayer.SEEK = "SEEK";

  let Twitch = null;
  const windowListeners = {};
  const window = {
    innerWidth: width,
    innerHeight: height,
    location: {
      search,
      hostname: "reng1n.github.io"
    },
    Twitch: null,
    addEventListener(name, callback) {
      (windowListeners[name] ||= []).push(callback);
    },
    fetch() { return Promise.resolve({ ok: true }); },
    webkit: {
      messageHandlers: {
        twinPlayer: { postMessage(payload) { messages.push(payload); } }
      }
    }
  };

  const context = {
    window,
    document,
    navigator: { userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 12_5_8 like Mac OS X)", platform: "iPhone" },
    Twitch,
    URLSearchParams,
    MutationObserver: FakeMutationObserver,
    IntersectionObserver: FakeIntersectionObserver,
    setTimeout: setTimer,
    clearTimeout: clearTimer,
    console,
    Twitch: null
  };
  vm.runInNewContext(source, context, { filename: "player/index.html:inline-script" });

  return {
    window,
    messages,
    scriptNodes,
    iframeNodes,
    dispatch(name, event) {
      (windowListeners[name] || []).forEach(callback => callback(event || {}));
    },
    resize(nextWidth, nextHeight) {
      window.innerWidth = nextWidth;
      window.innerHeight = nextHeight;
      document.documentElement.clientWidth = nextWidth;
      document.documentElement.clientHeight = nextHeight;
      (windowListeners.resize || []).forEach(callback => callback());
    },
    get playerTransform() { return root.style.transform; },
    advance,
    get player() { return playerInstance || window.twinPlayer; },
    loadSDK(expectPlayer = true) {
      assert.equal(scriptNodes.length, 1, "initial SDK script should be appended");
      Twitch = { Player: FakePlayer };
      window.Twitch = Twitch;
      context.Twitch = Twitch;
      scriptNodes[0].onload();
      playerInstance = window.twinPlayer;
      if (expectPlayer) assert.ok(playerInstance, "SDK load should create the Twitch player");
    },
    failSDKAttempt(index) {
      assert.ok(scriptNodes[index], "expected SDK retry script to exist");
      scriptNodes[index].onerror();
    }
  };
}

function eventNames(harness) {
  return harness.messages.map(message => message.event);
}

{
  const harness = createHarness();
  harness.loadSDK();
  assert.ok(eventNames(harness).includes("WRAPPER_VERSION"), "wrapper version must be the first bridge event");
  assert.ok(harness.messages[0].message.indexOf("2026.12.19.1") === 0, "wrapper version must be sent first");
  assert.ok(eventNames(harness).includes("SCRIPT_LOADED"));
  assert.ok(eventNames(harness).includes("LAYOUT_SMALL"));
  assert.equal(harness.player.options.channel, "test_channel");
  assert.equal(harness.player.options.autoplay, false,
    "Twitch playback must wait for an explicit user action");
  assert.equal(harness.player.options.width, 400);
  assert.equal(harness.player.options.height, 300);
  assert.equal(harness.player.options.parent[0], "reng1n.github.io",
    "Twitch Embed must receive the hosted parent hostname");
  harness.player.emit("READY");
  ["PLAY", "PLAYING", "PAUSE", "ENDED", "OFFLINE", "ONLINE", "PLAYBACK_BLOCKED", "SEEK"]
    .forEach(event => harness.player.emit(event));
  for (const event of ["PLAY", "PLAYING", "PAUSE", "ENDED", "OFFLINE", "ONLINE", "PLAYBACK_BLOCKED", "SEEK"]) {
    assert.ok(eventNames(harness).includes(event), event + " must reach the native bridge");
  }
  assert.equal(harness.window.twinPlayerReady, true);
  assert.ok(eventNames(harness).includes("READY"));
  assert.ok(harness.messages.every(message => message.generation === 17),
    "every bridge message must carry the active generation");
  harness.advance(60000);
  assert.ok(!eventNames(harness).includes("PLAYER_FALLBACK_LOADING"),
    "a READY player must not fall back after its timeout is cleared");
}

{
  const harness = createHarness();
  harness.loadSDK();
  harness.advance(30000);
  assert.ok(eventNames(harness).includes("PLAYER_FALLBACK_LOADING"),
    "a Twitch SDK that never sends READY must enter fallback");
  assert.equal(harness.iframeNodes.length, 2,
    "the SDK iframe should be replaced by exactly one direct fallback iframe");
  const fallback = harness.iframeNodes[harness.iframeNodes.length - 1];
  harness.resize(667, 375);
  assert.equal(eventNames(harness).filter(name => name === "LAYOUT_OK").length, 1,
    "switching from SDK to iframe fallback must not register duplicate resize listeners");
  fallback.onload();
  assert.ok(eventNames(harness).includes("PLAYER_FALLBACK_DOCUMENT_LOADED"));
  const readyMessage = harness.messages.find(message => message.event === "PLAYER_FALLBACK_DOCUMENT_LOADED");
  assert.match(readyMessage.message, /воспроизведение не подтверждено/i,
    "iframe document load must never be reported as confirmed video playback");
  assert.ok(!eventNames(harness).includes("PLAYING"));
}

{
  const harness = createHarness();
  harness.failSDKAttempt(0);
  harness.advance(1000);
  assert.equal(harness.scriptNodes.length, 2, "first SDK failure should schedule attempt two");
  harness.failSDKAttempt(1);
  harness.advance(2000);
  assert.equal(harness.scriptNodes.length, 3, "second SDK failure should schedule attempt three");
  harness.failSDKAttempt(2);
  assert.ok(eventNames(harness).includes("PLAYER_FALLBACK_LOADING"),
    "third SDK failure should enter direct iframe fallback");
  assert.equal(harness.iframeNodes.length, 1, "fallback must create only one iframe");
  harness.iframeNodes[0].onload();
  assert.equal(eventNames(harness).filter(name => name === "PLAYER_FALLBACK_DOCUMENT_LOADED").length, 1);
}


{
  const harness = createHarness("?video=123456789&generation=29");
  harness.loadSDK();
  assert.equal(harness.player.options.video, "v123456789",
    "VOD IDs must be passed to Twitch as video IDs");
  assert.equal(harness.player.options.channel, undefined,
    "VOD playback must not be initialized as a channel");
  harness.player.emit("READY");
  assert.ok(harness.messages.every(message => message.generation === 29),
    "VOD bridge messages must retain their own generation");
}

{
  const harness = createHarness("?generation=31");
  harness.loadSDK(false);
  assert.ok(eventNames(harness).includes("PLAYER_ERROR"),
    "missing channel and VOD identifiers must fail clearly");
  assert.equal(harness.iframeNodes.length, 0,
    "invalid player input must not create an iframe");
}

{
  const harness = createHarness();
  harness.loadSDK();
  harness.advance(30000);
  const fallback = harness.iframeNodes[harness.iframeNodes.length - 1];
  fallback.onerror();
  assert.ok(eventNames(harness).includes("PLAYER_FALLBACK_ERROR"),
    "fallback iframe network errors must be reported");
  harness.advance(30000);
  assert.equal(eventNames(harness).filter(name => name === "PLAYER_FALLBACK_TIMEOUT").length, 0,
    "iframe error must cancel its fallback timeout");
}

{
  const harness = createHarness();
  harness.loadSDK();
  harness.advance(30000);
  const fallback = harness.iframeNodes[harness.iframeNodes.length - 1];
  fallback.onload();
  harness.advance(30000);
  assert.equal(eventNames(harness).filter(name => name === "PLAYER_FALLBACK_TIMEOUT").length, 0,
    "iframe load must cancel the fallback timeout");
}

{
  const harness = createHarness();
  harness.advance(21000);
  assert.equal(harness.scriptNodes.length, 2,
    "SDK script timeout must schedule a second attempt");
  harness.failSDKAttempt(1);
  harness.advance(2000);
  assert.equal(harness.scriptNodes.length, 3,
    "a later SDK error must preserve the bounded retry sequence");
  harness.failSDKAttempt(2);
  assert.ok(eventNames(harness).includes("PLAYER_FALLBACK_LOADING"),
    "SDK timeout followed by failures must reach fallback");
}


{
  const portrait = createHarness("?channel=test_channel&generation=2", 375, 260);
  portrait.loadSDK();
  assert.match(portrait.playerTransform, /scale\(0\.8666/,
    "portrait layout must scale the 400x300 player to fit the 260pt viewport height");
}

{
  const landscape = createHarness("?channel=test_channel&generation=3", 667, 375);
  landscape.loadSDK();
  assert.match(landscape.playerTransform, /scale\(1\)/,
    "landscape layout with at least 400x300 points must not shrink the player");
}

{
  const harness = createHarness("?video=987654321&generation=44");
  harness.loadSDK();
  harness.advance(30000);
  const fallback = harness.iframeNodes[harness.iframeNodes.length - 1];
  assert.match(fallback.src, /video=v987654321/,
    "VOD fallback must preserve the video ID");
  assert.match(fallback.src, /parent=reng1n\.github\.io/,
    "VOD fallback must preserve the Twitch parent hostname");
}


{
  const harness = createHarness();
  harness.scriptNodes[0].onload();
  assert.ok(eventNames(harness).includes("SCRIPT_RETRY"),
    "a script load without Twitch.Player must be treated as an SDK failure");
  assert.equal(harness.iframeNodes.length, 0,
    "a missing Twitch.Player object must retry SDK loading before iframe fallback");
  harness.advance(1000);
  assert.equal(harness.scriptNodes.length, 2,
    "a script without Twitch.Player must schedule the next SDK attempt");
}

{
  const harness = createHarness();
  harness.loadSDK();
  harness.advance(60000);
  assert.ok(eventNames(harness).includes("PLAYER_FALLBACK_TIMEOUT"),
    "a fallback iframe that never loads must report its 30-second timeout");
  assert.equal(eventNames(harness).filter(name => name === "PLAYER_FALLBACK_DOCUMENT_LOADED").length, 0,
    "a timed-out iframe must never be reported as loaded");
  assert.equal(harness.iframeNodes.length, 2,
    "the READY timeout must create only one fallback iframe");
}


{
  const harness = createHarness("?channel=test_channel&generation=4", 375, 260);
  harness.loadSDK();
  assert.match(harness.playerTransform, /scale\(0\.8666/);
  harness.resize(667, 375);
  assert.match(harness.playerTransform, /scale\(1\)/,
    "orientation change to landscape must expand the player to its full 400x300 size");
  assert.equal(eventNames(harness).filter(name => name === "LAYOUT_OK").length, 1,
    "landscape resize must report the usable viewport state");
  harness.resize(375, 260);
  assert.match(harness.playerTransform, /scale\(0\.8666/,
    "orientation change back to portrait must refit the player");
  assert.equal(eventNames(harness).filter(name => name === "LAYOUT_SMALL").length, 2,
    "both initial and restored portrait layouts must report a small viewport");
}

{
  const harness = createHarness();
  harness.loadSDK();
  harness.dispatch("error", { message: "mock script failure", filename: "https://player.twitch.tv/js/embed/v1.js", lineno: 42 });
  const errors = harness.messages.filter(message => message.event === "JS_ERROR");
  assert.equal(errors.length, 1, "window error must be forwarded to the native bridge");
  assert.match(errors[0].message, /mock script failure/);
  assert.ok(errors[0].message.includes("embed/v1.js:42"));
  for (let i = 0; i < 8; i++) harness.dispatch("error", { message: "repeated", filename: "test.js", lineno: i + 1 });
  assert.equal(harness.messages.filter(message => message.event === "JS_ERROR").length, 5,
    "no more than five JS errors may be forwarded per page load");
}

{
  const harness = createHarness();
  harness.loadSDK();
  harness.player.emit("READY");
  harness.advance(25000);
  assert.ok(eventNames(harness).includes("PLAYER_READY_NO_PLAYING"),
    "READY without PLAYING and without a Play action must be reported honestly");
  harness.player.emit("PLAY");
  harness.advance(25000);
  assert.equal(eventNames(harness).filter(name => name === "PLAYER_READY_NO_PLAYING").length, 1,
    "the no-PLAYING warning must not repeat after a user Play action");
  assert.ok(!eventNames(harness).includes("PLAYER_FALLBACK_DOCUMENT_LOADED"),
    "iframe document load is not playback success");
}

{
  const harness = createHarness();
  harness.window.fetch = undefined;
  // A fresh VM is required so capability checks observe the missing fetch.
  const sourceWithMissingFetch = source;
  const messages = [];
  const window = {
    location: { search: "?channel=test_channel", hostname: "reng1n.github.io" },
    addEventListener() {},
    webkit: { messageHandlers: { twinPlayer: { postMessage(payload) { messages.push(payload); } } } }
  };
  window.fetch = undefined;
  const context = {
    window,
    navigator: { userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 12_5_8 like Mac OS X)", platform: "iPhone" },
    document: {
      documentElement: { clientWidth: 400, clientHeight: 300 },
      getElementById() { return { style: {} }; }
    },
    URLSearchParams,
    MutationObserver: function () {},
    IntersectionObserver: function () {},
    setTimeout,
    clearTimeout
  };
  vm.runInNewContext(sourceWithMissingFetch, context, { filename: "player/index.html:missing-fetch" });
  assert.ok(messages.some(message => message.event === "PLAYER_UNSUPPORTED" && /fetch/.test(message.message)),
    "missing fetch must fail immediately with PLAYER_UNSUPPORTED");
}

console.log("PASS: channel/VOD startup, version and JS error bridge, capability checks, honest PLAYING status, parent/autoplay settings, resize, retries and fallback lifecycle.");
