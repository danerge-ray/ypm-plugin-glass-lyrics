import test from "node:test";
import assert from "node:assert/strict";

import {
  DEFAULTS,
  clampNumber,
  normalizeColor,
  normalizeConfig,
  normalizeLyricsSnapshot,
  parseLrc,
} from "../lib/config.js";

test("normalizeColor accepts 3/6/8 digit hex with or without #", () => {
  assert.equal(normalizeColor("#fff"), "#FFFFFF");
  assert.equal(normalizeColor("ffd166"), "#FFD166");
  assert.equal(normalizeColor(" #ffd166e6 "), "#FFD166E6");
  assert.equal(normalizeColor("not-a-color"), DEFAULTS.playedColor);
  assert.equal(normalizeColor("#12"), DEFAULTS.playedColor);
  assert.equal(normalizeColor(null), DEFAULTS.playedColor);
});

test("clampNumber rounds and clamps, with a fallback for bad values", () => {
  assert.equal(clampNumber("31.6", 16, 96, 32), 32);
  assert.equal(clampNumber(1, 16, 96, 32), 16);
  assert.equal(clampNumber(1000, 280, 2000, 720), 1000);
  assert.equal(clampNumber("", 280, 2000, 720), 720);
  assert.equal(clampNumber("abc", 280, 2000, 720), 720);
});

test("normalizeConfig applies defaults, clamps and boolean coercion", () => {
  assert.deepEqual(normalizeConfig({}), {
    playedColor: "#FFFFFF",
    unplayedColor: "#FFFFFFA6",
    fontSize: 32,
    width: 720,
    locked: false,
    visible: true,
    marquee: true,
  });
  assert.deepEqual(
    normalizeConfig({ textColor: "#ffd166", unplayedColor: "#00ff0080", fontSize: "120", width: "100", locked: "true" }),
    { playedColor: "#FFD166", unplayedColor: "#00FF0080", fontSize: 96, width: 280, locked: true, visible: true, marquee: true },
  );
  assert.deepEqual(
    normalizeConfig({ visible: "", marquee: "false", locked: "" }),
    {
      playedColor: "#FFFFFF",
      unplayedColor: "#FFFFFFA6",
      fontSize: 32,
      width: 720,
      locked: false,
      visible: false,
      marquee: false,
    },
  );
});

test("parseLrc handles centiseconds, milliseconds, multiple stamps and metadata", () => {
  const lrc = [
    "[ar:Demo]",
    "[00:12.34]Hello",
    "[00:15.5]World",
    "[00:01.00][00:03.00]Again",
    "[00:20.125]Tail",
    "plain text",
  ].join("\n");
  assert.deepEqual(parseLrc(lrc), [
    { start: 1000, text: "Again" },
    { start: 3000, text: "Again" },
    { start: 12340, text: "Hello" },
    { start: 15500, text: "World" },
    { start: 20125, text: "Tail" },
  ]);
});

test("normalizeLyricsSnapshot keeps normalized lines and falls back to LRC", () => {
  const track = { source: "netease", id: "42", name: "Song" };
  const normalized = normalizeLyricsSnapshot({
    track,
    loading: false,
    lyrics: {
      lrc: "[00:01.00]unused",
      translation: "translation",
      lines: [
        {
          start: 5000,
          end: 9000,
          text: "Second",
          translation: "ignored",
          words: [{ start: 5000, end: 6200, text: "Se" }, { start: 6200, end: 9000, text: "cond" }],
        },
        { start: 1000.4, text: "First" },
        { start: "bad", text: "skip" },
      ],
    },
  });
  assert.deepEqual(normalized, {
    track,
    loading: false,
    lyrics: {
      lines: [
        { start: 1000, text: "First" },
        {
          start: 5000,
          end: 9000,
          text: "Second",
          words: [{ start: 5000, end: 6200, text: "Se" }, { start: 6200, end: 9000, text: "cond" }],
        },
      ],
    },
  });

  const fallback = normalizeLyricsSnapshot({
    track,
    loading: false,
    lyrics: { lrc: "[00:02.00]From LRC" },
  });
  assert.deepEqual(fallback.lyrics.lines, [{ start: 2000, text: "From LRC" }]);

  assert.equal(normalizeLyricsSnapshot({ track, loading: false, lyrics: null }).lyrics, null);
  assert.equal(normalizeLyricsSnapshot(null).track, null);
});
