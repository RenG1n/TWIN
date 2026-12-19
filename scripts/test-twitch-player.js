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

function createHarness() {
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
    documentElement: { clientWidth: 375, clientHeight: 260 },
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
  const window = {
    innerWidth: 375,
    innerHeight: 260,
    location: {
      search: "?channel=test_channel&generation=17",
      hostname: "reng1n.github.io"
    },
    Twitch: null,
    addEventListener() {},
    webkit: {
      messageHandlers: {
        twinPlayer: { postMessage(payload) { messages.push(payload); } }
      }
    }
  };

  const context = {
    window,
    document,
    Twitch,
    URLSearchParams,
    MutationObserver: FakeMutationObserver,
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
    advance,
    get player() { return playerInstance || window.twinPlayer; },
    loadSDK() {
      assert.equal(scriptNodes.length, 1, "initial SDK script should be appended");
      Twitch = { Player: FakePlayer };
      window.Twitch = Twitch;
      context.Twitch = Twitch;
      scriptNodes[0].onload();
      playerInstance = window.twinPlayer;
      assert.ok(playerInstance, "SDK load should create the Twitch player");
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
  assert.ok(eventNames(harness).includes("SCRIPT_LOADED"));
  assert.ok(eventNames(harness).includes("LAYOUT_SMALL"));
  assert.equal(harness.player.options.channel, "test_channel");
  harness.player.emit("READY");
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
  fallback.onload();
  assert.ok(eventNames(harness).includes("PLAYER_FALLBACK_READY"));
  const readyMessage = harness.messages.find(message => message.event === "PLAYER_FALLBACK_READY");
  assert.match(readyMessage.message, /не подтверждает воспроизведение видео/i,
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
  assert.equal(eventNames(harness).filter(name => name === "PLAYER_FALLBACK_READY").length, 1);
}

console.log("PASS: Twitch player SDK ready, READY timeout fallback, SDK retry limit, generation tagging, and honest iframe load reporting.");
