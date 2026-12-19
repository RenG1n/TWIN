#!/usr/bin/env node
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const htmlPath = path.join(__dirname, "..", "player", "compat.html");
const html = fs.readFileSync(htmlPath, "utf8");
const scripts = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script\s*>/gi)];
assert.equal(scripts.length, 1, "compat.html must contain one inline diagnostic script");
const source = scripts[0][1];

assert.match(html, /<html lang="ru">/, "diagnostic page must be localized in Russian");
assert.match(html, /width:400px;height:300px/, "official player layout box must remain 400x300 CSS px");
assert.match(source, /https:\/\/player\.twitch\.tv\/js\/embed\/v1\.js/,
  "the diagnostic must load the official Twitch Embed SDK");
assert.match(source, /https:\/\/player\.twitch\.tv\//,
  "the iframe comparison must use the official Twitch player host");
assert.match(source, /parent:\[window\.location\.hostname\]/,
  "the SDK must receive the current hosted parent hostname");
assert.match(source, /encodeURIComponent\(window\.location\.hostname\)/,
  "the direct iframe must receive the current hosted parent hostname");
assert.match(source, /autoplay:false/, "the SDK player must not autoplay");
assert.match(source, /autoplay=false/, "the direct iframe must not autoplay");
assert.match(source, /startSDKButton\.addEventListener\('click',startSDK\)/,
  "SDK startup must require an explicit user tap");
assert.match(source, /startIframeButton\.addEventListener\('click',startIframe\)/,
  "direct iframe startup must require an explicit user tap");

for (const event of ["READY", "PLAY", "PLAYING", "PAUSE", "ENDED", "OFFLINE", "ONLINE", "PLAYBACK_BLOCKED"]) {
  assert.ok(source.includes("'" + event + "'"), "diagnostic must record " + event);
}
assert.ok(source.includes("IFRAME_DOCUMENT_LOADED"),
  "iframe document load must be recorded as its own milestone");
assert.match(html, /не подтверждает запуск видео/i,
  "the UI must explain that iframe load does not prove playback");
assert.match(html, /проверь изображение и звук/i,
  "the user must be asked to verify real picture and sound");

assert.doesNotMatch(html, /gql\.twitch\.tv\/gql|usher\.ttvnw\.net|streamPlaybackAccessToken|videoPlaybackAccessToken|\.m3u8/i,
  "the diagnostic must not use undocumented Twitch playback endpoints or direct media playlists");

console.log("PASS: official Embed/iframe diagnostics, explicit user start, parent, player dimensions, event milestones, and no private playback endpoints.");
