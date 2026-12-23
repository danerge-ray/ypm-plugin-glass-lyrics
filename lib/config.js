// Pure configuration and lyric normalization helpers shared by the plugin and tests.

export const DEFAULTS = Object.freeze({
  playedColor: "#FFFFFF",
  unplayedColor: "#FFFFFFA6",
  fontSize: 32,
  width: 720,
  locked: false,
  visible: true,
  marquee: true,
});

const HEX = /^#?([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$/i;

export function normalizeColor(value, fallback = DEFAULTS.playedColor) {
  if (typeof value !== "string") return fallback;
  const match = HEX.exec(value.trim());
  if (!match) return fallback;
  let hex = match[1].toUpperCase();
  if (hex.length === 3) {
    hex = hex
      .split("")
      .map((part) => part + part)
      .join("");
  }
  return "#" + hex;
}

export function clampNumber(value, min, max, fallback) {
  let number;
  if (typeof value === "number") {
    number = value;
  } else if (typeof value === "string" && value.trim() !== "") {
    number = Number(value.trim());
  } else {
    return fallback;
  }
  if (!Number.isFinite(number)) return fallback;
  return Math.min(max, Math.max(min, Math.round(number)));
}

export function normalizeConfig(raw = {}) {
  return {
    playedColor: normalizeColor(raw.textColor ?? raw.playedColor),
    unplayedColor: normalizeColor(raw.unplayedColor, DEFAULTS.unplayedColor),
    fontSize: clampNumber(raw.fontSize, 16, 96, DEFAULTS.fontSize),
    width: clampNumber(raw.width, 280, 2000, DEFAULTS.width),
    locked: raw.locked === true || raw.locked === "true",
    visible: raw.visible === undefined || raw.visible === null ? true : raw.visible === true || raw.visible === "true",
    marquee: raw.marquee === undefined || raw.marquee === null ? true : raw.marquee === true || raw.marquee === "true",
  };
}

// Fallback for sources that only expose raw LRC through host.player.lyrics().
// The host normally supplies normalized `lines`, so this is only a safety net.
export function parseLrc(text) {
  if (typeof text !== "string" || text.length === 0) return [];
  const lines = [];
  const stamp = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g;
  for (const rawLine of text.split(/\r?\n/)) {
    const stamps = [];
    let match;
    stamp.lastIndex = 0;
    while ((match = stamp.exec(rawLine)) !== null) {
      const minutes = Number(match[1]);
      const seconds = Number(match[2]);
      const fraction = match[3] || "";
      const millis = fraction.length === 1
        ? Number(fraction) * 100
        : fraction.length === 2
          ? Number(fraction) * 10
          : fraction.length === 3
            ? Number(fraction)
            : 0;
      stamps.push((minutes * 60 + seconds) * 1000 + millis);
    }
    if (stamps.length === 0) continue;
    const lyric = rawLine.replace(stamp, "").trim();
    for (const start of stamps) lines.push({ start, text: lyric });
  }
  lines.sort((a, b) => a.start - b.start);
  return lines;
}

// Keep only what the single-line overlay needs. The plugin never forwards
// player internals, cookies or account data: the host snapshots are public.
export function normalizeLyricsSnapshot(snapshot) {
  const result = {
    track: snapshot && typeof snapshot === "object" ? snapshot.track ?? null : null,
    loading: Boolean(snapshot && snapshot.loading === true),
    lyrics: null,
  };
  const raw = snapshot && typeof snapshot === "object" ? snapshot.lyrics : null;
  if (!raw || typeof raw !== "object") return result;

  let lines = [];
  if (Array.isArray(raw.lines)) {
    for (const line of raw.lines) {
      if (!line || typeof line !== "object") continue;
      const start = Number(line.start);
      if (!Number.isFinite(start)) continue;
      const normalized = {
        start: Math.max(0, Math.round(start)),
        text: typeof line.text === "string" ? line.text : "",
      };
      const end = Number(line.end);
      if (Number.isFinite(end)) normalized.end = Math.max(normalized.start, Math.round(end));
      if (Array.isArray(line.words)) {
        const words = [];
        for (const word of line.words) {
          if (!word || typeof word !== "object") continue;
          const wordStart = Number(word.start);
          if (!Number.isFinite(wordStart)) continue;
          const normalizedWord = {
            start: Math.max(0, Math.round(wordStart)),
            text: typeof word.text === "string" ? word.text : "",
          };
          const wordEnd = Number(word.end);
          if (Number.isFinite(wordEnd)) normalizedWord.end = Math.max(normalizedWord.start, Math.round(wordEnd));
          words.push(normalizedWord);
        }
        if (words.length > 0) normalized.words = words;
      }
      lines.push(normalized);
    }
  }
  if (lines.length === 0 && typeof raw.lrc === "string") {
    lines = parseLrc(raw.lrc);
  }
  lines.sort((a, b) => a.start - b.start);

  if (lines.length > 0 || typeof raw.lrc === "string" || typeof raw.translation === "string") {
    result.lyrics = { lines };
  }
  return result;
}
