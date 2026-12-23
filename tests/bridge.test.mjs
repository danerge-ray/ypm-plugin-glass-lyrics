import test from "node:test";
import assert from "node:assert/strict";

import { LyricsBridge } from "../lib/bridge.js";

const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class MockProcess {
  constructor() {
    this.writes = [];
    this.incoming = [];
    this.waiters = [];
    this.closed = false;
  }

  write(text) {
    this.writes.push(JSON.parse(text));
  }

  readLine() {
    if (this.incoming.length) return Promise.resolve(this.incoming.shift());
    if (this.closed) return Promise.resolve(null);
    return new Promise((resolve) => this.waiters.push(resolve));
  }

  push(line) {
    if (this.waiters.length) this.waiters.shift()(line);
    else this.incoming.push(line);
  }

  closeStdin() {
    this.closed = true;
    while (this.waiters.length) this.waiters.shift()(null);
  }

  wait() {
    return Promise.resolve(0);
  }
}

class MockHost {
  constructor() {
    this.dataDir = "/tmp/glass-data";
    this.dir = "/tmp/glass-plugin";
    this.settings = { textColor: "#fff", unplayedColor: "#ffcc0080", fontSize: "30", width: "640", locked: "", visible: "true", marquee: "true" };
    this.proc = new MockProcess();
    this.spawned = null;
    this.chmodSpawned = null;
    this.spawnError = null;
    this.toasts = [];
    this.track = { source: "netease", id: "42", name: "Song" };
    this.state = {
      track: this.track,
      playing: true,
      position: 62000,
      duration: 200000,
      updatedAt: 1000,
    };
    this.lyrics = {
      track: this.track,
      loading: false,
      lyrics: { lines: [{ start: 1000, text: "First" }] },
    };
    this.player = {
      current: async () => this.state,
      lyrics: async () => this.lyrics,
    };
    this.ui = { toast: (text) => this.toasts.push(text) };
  }

  setting(key) {
    return this.settings[key] ?? "";
  }

  spawn(command, args) {
    if (command === "/bin/chmod") {
      this.chmodSpawned = { command, args };
      return new MockProcess();
    }
    this.spawned = { command, args };
    if (this.spawnError) throw this.spawnError;
    return this.proc;
  }
}

test("start sends normalized config, initial state and lyrics", async () => {
  const host = new MockHost();
  const bridge = new LyricsBridge(host, { pollIntervalMs: 1000 });
  await bridge.start();
  assert.deepEqual(host.spawned, {
    command: "runtime/glass-lyrics",
    args: ["--settings", "/tmp/glass-data/settings.json"],
  });
  assert.deepEqual(host.chmodSpawned, {
    command: "/bin/chmod",
    args: ["+x", "/tmp/glass-plugin/runtime/glass-lyrics"],
  });
  assert.deepEqual(host.proc.writes[0], {
    type: "config",
    playedColor: "#FFFFFF",
    unplayedColor: "#FFCC0080",
    fontSize: 30,
    width: 640,
    locked: false,
    visible: true,
    marquee: true,
  });
  assert.deepEqual(host.proc.writes[1], { type: "state", ...host.state });
  assert.deepEqual(host.proc.writes[2], {
    type: "lyrics",
    track: host.track,
    loading: false,
    lyrics: { lines: [{ start: 1000, text: "First" }] },
  });
  bridge.stop();
  assert.equal(host.proc.closed, true);
});

test("playback forwards a fresh state snapshot; lyricsChanged forwards normalized lyrics", async () => {
  const host = new MockHost();
  const bridge = new LyricsBridge(host, { pollIntervalMs: 1000 });
  await bridge.start();
  host.proc.writes.length = 0;

  host.state = { ...host.state, playing: false, position: 70000, updatedAt: 2000 };
  await bridge.handlePlayback();
  assert.deepEqual(host.proc.writes, [{ type: "state", ...host.state }]);

  host.proc.writes.length = 0;
  await bridge.handleLyrics({
    track: host.track,
    loading: false,
    lyrics: { lines: [{ start: 0, text: "A", end: 5, translation: "x" }] },
  });
  assert.deepEqual(host.proc.writes, [{
    type: "lyrics",
    track: host.track,
    loading: false,
    lyrics: { lines: [{ start: 0, text: "A", end: 5 }] },
  }]);
  bridge.stop();
});

test("settings changes are polled and pushed without restarting the overlay", async () => {
  const host = new MockHost();
  const bridge = new LyricsBridge(host, { pollIntervalMs: 10 });
  await bridge.start();
  host.proc.writes.length = 0;

  host.settings = { textColor: "#1a1a1a", unplayedColor: "#8899aaff", fontSize: "48", width: "900", locked: "true", visible: "", marquee: "" };
  await delay(35);
  assert.equal(host.proc.writes.length, 1);
  assert.deepEqual(host.proc.writes[0], {
    type: "config",
    playedColor: "#1A1A1A",
    unplayedColor: "#8899AAFF",
    fontSize: 48,
    width: 900,
    locked: true,
    visible: false,
    marquee: false,
  });

  await delay(30);
  assert.equal(host.proc.writes.length, 1, "unchanged settings must not resend config");
  bridge.stop();
});

test("spawn failure warns, toasts once, and does not throw", async () => {
  const host = new MockHost();
  host.spawnError = new Error("starting programs is not allowed");
  const warnings = [];
  const originalWarn = console.warn;
  console.warn = (...args) => warnings.push(args.join(" "));
  try {
    const bridge = new LyricsBridge(host, { pollIntervalMs: 10 });
    await bridge.start();
    assert.equal(bridge.proc, null);
    assert.equal(host.toasts.length, 1);
    assert.match(warnings[0], /overlay did not start/);
  } finally {
    console.warn = originalWarn;
  }
});

test("overlay events are consumed without breaking the bridge", async () => {
  const host = new MockHost();
  const logs = [];
  const originalLog = console.log;
  console.log = (...args) => logs.push(args.join(" "));
  try {
    const bridge = new LyricsBridge(host, { pollIntervalMs: 1000 });
    await bridge.start();
    host.proc.push(JSON.stringify({ event: "ready", pid: 123 }));
    host.proc.push("not json");
    host.proc.push(JSON.stringify({ event: "lockChanged", locked: true }));
    await delay(10);
    assert.ok(logs.some((line) => line.includes("overlay ready (pid 123)")));
    assert.ok(logs.some((line) => line.includes("overlay locked")));
    bridge.stop();
  } finally {
    console.log = originalLog;
  }
});

test("right-click menu settings override host polling until host settings change", async () => {
  const host = new MockHost();
  const logs = [];
  const originalLog = console.log;
  console.log = (...args) => logs.push(args.join(" "));
  try {
    const bridge = new LyricsBridge(host, { pollIntervalMs: 10 });
    await bridge.start();
    host.proc.writes.length = 0;

    host.proc.push(JSON.stringify({
      event: "settingsChanged",
      settings: { width: "520", fontSize: "40", textColor: "#FFD166", locked: "true", unplayedColor: "#FFE8C7A6" },
    }));
    await delay(30);
    assert.ok(host.proc.writes.length >= 1);
    assert.deepEqual(host.proc.writes.at(-1), {
      type: "config",
      playedColor: "#FFD166",
      unplayedColor: "#FFE8C7A6",
      fontSize: 40,
      width: 520,
      locked: true,
      visible: true,
      marquee: true,
    });
    assert.ok(logs.some((line) => line.includes("overlay menu changed")));

    // Saving the host's settings dialog changes host.setting() values and
    // must win again over the native menu overrides.
    host.settings = { ...host.settings, width: "900" };
    await delay(30);
    assert.deepEqual(host.proc.writes.at(-1), {
      type: "config",
      playedColor: "#FFFFFF",
      unplayedColor: "#FFCC0080",
      fontSize: 30,
      width: 900,
      locked: false,
      visible: true,
      marquee: true,
    });
    bridge.stop();
  } finally {
    console.log = originalLog;
  }
});
