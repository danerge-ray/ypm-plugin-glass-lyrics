import { LyricsBridge } from "./lib/bridge.js";

const bridge = new LyricsBridge(host);

// Do not start processes during module evaluation; let the host finish loading.
setTimeout(() => {
  bridge.start();
}, 0);

// YesPlayMusic calls this on track / play / pause / seek changes. The host
// snapshot carries position + updatedAt, which the overlay interpolates at 60 fps.
export async function playback() {
  await bridge.handlePlayback();
}

// Sent once when the current track's lyrics finish loading or change.
export async function lyricsChanged(snapshot) {
  await bridge.handleLyrics(snapshot);
}
