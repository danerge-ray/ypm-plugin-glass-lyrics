import { normalizeConfig, normalizeLyricsSnapshot } from "./config.js";

const DEFAULT_COMMAND = "runtime/glass-lyrics";

/**
 * Forwards the low-frequency YesPlayMusic player snapshots to the native
 * overlay process over newline-delimited JSON on stdin.
 *
 * The host has no settings-changed callback, so plugin settings are polled.
 * That keeps color / font size / width / lock changes live without a reload.
 */
export class LyricsBridge {
  constructor(host, options = {}) {
    this.host = host;
    this.command = options.command ?? DEFAULT_COMMAND;
    this.pollIntervalMs = options.pollIntervalMs ?? 500;
    this.proc = null;
    this.timer = null;
    this.stopped = true;
    this.configSignature = "";
    this.nativeSettings = {};
    this.rawSignature = null;
  }

  async start() {
    if (!this.stopped) return;
    this.stopped = false;
    this.configSignature = "";
    this.nativeSettings = {};
    this.rawSignature = null;
    try {
      // Some installers / manual copies drop the executable bit (0644). The
      // host then reports "runtime/glass-lyrics was not found" even though the
      // file exists, so repair the mode before spawning the overlay.
      if (typeof this.host.dir === "string" && this.host.dir) {
        try {
          const chmod = this.host.spawn("/bin/chmod", ["+x", this.host.dir + "/" + this.command]);
          if (chmod && typeof chmod.wait === "function") await chmod.wait();
        } catch (_) {}
      }
      const args = typeof this.host.dataDir === "string" && this.host.dataDir
        ? ["--settings", this.host.dataDir + "/settings.json"]
        : [];
      this.proc = this.host.spawn(this.command, args);
    } catch (error) {
      this.proc = null;
      console.warn(`glass-lyrics: overlay did not start: ${error && error.message ? error.message : error}`);
      try {
        this.host.ui?.toast?.("歌词浮窗未启动：请在插件设置中允许运行本地程序。");
      } catch (_) {}
      return;
    }

    this.pushConfig(true);
    this.watchOutput(this.proc);
    await this.refreshAll();
    this.timer = setInterval(() => this.pushConfig(), this.pollIntervalMs);
    // Node's Timeout has unref(); QuickJS returns a plain timer id.
    if (this.timer && typeof this.timer.unref === "function") this.timer.unref();
  }

  stop() {
    this.stopped = true;
    if (this.timer !== null) clearInterval(this.timer);
    this.timer = null;
    const proc = this.proc;
    this.proc = null;
    try {
      proc?.closeStdin?.();
    } catch (_) {}
  }

  readRawSettings() {
    return {
      textColor: this.host.setting("textColor"),
      unplayedColor: this.host.setting("unplayedColor"),
      fontSize: this.host.setting("fontSize"),
      width: this.host.setting("width"),
      locked: this.host.setting("locked"),
      visible: this.host.setting("visible"),
      marquee: this.host.setting("marquee"),
    };
  }

  readSettings() {
    const raw = this.readRawSettings();
    const signature = JSON.stringify(raw);
    if (this.rawSignature === null) {
      this.rawSignature = signature;
    } else if (signature !== this.rawSignature) {
      // The user saved the host's plugin settings dialog: its values win
      // again over any temporary right-click overrides.
      this.rawSignature = signature;
      this.nativeSettings = {};
    }
    const effective = { ...raw };
    for (const key of Object.keys(raw)) {
      const override = this.nativeSettings[key];
      if (typeof override === "string") effective[key] = override;
    }
    return normalizeConfig(effective);
  }

  pushConfig(force = false) {
    if (!this.proc) return false;
    const config = this.readSettings();
    const signature = JSON.stringify(config);
    if (!force && signature === this.configSignature) return false;
    if (!this.send({ type: "config", ...config })) return false;
    this.configSignature = signature;
    return true;
  }

  send(message) {
    if (!this.proc) return false;
    try {
      this.proc.write(JSON.stringify(message) + "\n");
      return true;
    } catch (error) {
      console.warn(`glass-lyrics: could not write to overlay: ${error && error.message ? error.message : error}`);
      return false;
    }
  }

  async watchOutput(proc) {
    try {
      while (this.proc === proc) {
        const line = await proc.readLine();
        if (line === null || line === undefined) break;
        if (!line.trim()) continue;
        let event;
        try {
          event = JSON.parse(line);
        } catch (_) {
          continue;
        }
        if (event && event.event === "ready") {
          console.log(`glass-lyrics: overlay ready (pid ${event.pid ?? "?"})`);
        } else if (event && event.event === "lockChanged") {
          console.log(`glass-lyrics: overlay ${event.locked ? "locked" : "unlocked"}`);
        } else if (event && event.event === "settingsChanged" && event.settings && typeof event.settings === "object") {
          // Right-click menu changes are already applied natively and written
          // to settings.json. Remember them so the next 500 ms host poll does
          // not send the older in-memory host values back over the top.
          let changed = [];
          for (const [key, value] of Object.entries(event.settings)) {
            if (typeof value === "string") {
              this.nativeSettings[key] = value;
              changed.push(key);
            }
          }
          if (changed.length) console.log(`glass-lyrics: overlay menu changed ${changed.join(", ")}`);
        }
      }
    } catch (_) {}
  }

  async refreshAll() {
    const [state, lyrics] = await Promise.allSettled([
      this.host.player.current(),
      this.host.player.lyrics(),
    ]);
    if (state.status === "fulfilled") {
      this.send({ type: "state", ...(state.value ?? {}) });
    } else {
      console.warn("glass-lyrics: could not read player state");
    }
    if (lyrics.status === "fulfilled") {
      this.send({ type: "lyrics", ...normalizeLyricsSnapshot(lyrics.value) });
    } else {
      console.warn("glass-lyrics: could not read lyrics");
    }
  }

  async handlePlayback() {
    this.pushConfig();
    try {
      const state = await this.host.player.current();
      this.send({ type: "state", ...(state ?? {}) });
    } catch (_) {
      console.warn("glass-lyrics: could not read player state");
    }
  }

  async handleLyrics(snapshot) {
    this.pushConfig();
    let lyrics = snapshot;
    if (!lyrics) {
      try {
        lyrics = await this.host.player.lyrics();
      } catch (_) {
        console.warn("glass-lyrics: could not read lyrics");
        return;
      }
    }
    this.send({ type: "lyrics", ...normalizeLyricsSnapshot(lyrics) });
  }
}
