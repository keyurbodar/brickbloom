#!/usr/bin/env node
// Measure average advance widths for the theme fonts in headless Chromium.
//
// Writes tools/snapshot/font-metrics.json with per-font (uppercase, lowercase,
// digit, space, other and emoji) average char-width / font-size ratios. The
// snapshot tool feeds these into the Roblox mock's optional text measurement
// hook so auto-sized labels in previews have realistic widths.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";
import { fontFamily, fontFaceCss } from "../preview/lib/convert.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(HERE, "../..");
const OUT_PATH = path.join(HERE, "font-metrics.json");

const WEIGHTS = {
  Thin: 100,
  ExtraLight: 200,
  Light: 300,
  Regular: 400,
  Medium: 500,
  SemiBold: 600,
  Bold: 700,
  ExtraBold: 800,
  Heavy: 900,
};

function findChrome() {
  const candidates = [];
  if (process.env.CHROME_PATH) candidates.push(process.env.CHROME_PATH);
  const home = os.homedir();
  const pwCache = path.join(home, ".cache", "ms-playwright");
  if (fs.existsSync(pwCache)) {
    for (const entry of fs.readdirSync(pwCache).sort().reverse()) {
      if (!entry.startsWith("chromium")) continue;
      const base = path.join(pwCache, entry);
      const rels = [
        "chrome-headless-shell-linux64/chrome-headless-shell",
        "chrome-linux/chrome",
        "chrome-linux64/chrome",
        "chrome-headless-shell-linux64/headless_shell",
      ];
      for (const rel of rels) candidates.push(path.join(base, rel));
    }
  }
  for (const name of [
    "chromium",
    "chromium-browser",
    "google-chrome",
    "google-chrome-stable",
    "chrome-headless-shell",
  ]) {
    candidates.push(name);
  }
  for (const c of candidates) {
    if (c.includes(path.sep)) {
      if (fs.existsSync(c)) return c;
    } else {
      const r = spawnSync("which", [c], { encoding: "utf8" });
      if (r.status === 0 && r.stdout.trim()) return r.stdout.trim();
    }
  }
  throw new Error("No headless Chromium found. Set CHROME_PATH or install Playwright's Chromium.");
}

function collectFaces() {
  const themesDir = path.join(REPO_ROOT, "src/OpenUI/themes");
  const faces = new Map();
  for (const name of fs.readdirSync(themesDir).sort()) {
    if (!name.endsWith(".luau")) continue;
    if (name === "init.luau" || name === "util.luau") continue;
    const source = fs.readFileSync(path.join(themesDir, name), "utf8");
    const re = /Util\.font\(\s*"([^"]+)"\s*,\s*Enum\.FontWeight\.(\w+)/g;
    let m;
    while ((m = re.exec(source))) {
      const rawFamily = m[1];
      const weightName = m[2];
      const weight = WEIGHTS[weightName] ?? 400;
      const cssFamily = fontFamily(`rbxasset://fonts/families/${rawFamily}.json`);
      const key = `${rawFamily.toLowerCase()}|${weight}`;
      if (!faces.has(key)) {
        faces.set(key, { key, rawFamily, cssFamily, weight });
      }
    }
  }
  // Generic fallback used when an unmeasured font/weight shows up.
  faces.set("_fallback", {
    key: "_fallback",
    rawFamily: "SourceSansPro",
    cssFamily: fontFamily("SourceSansPro"),
    weight: 400,
  });
  return [...faces.values()];
}

function measure(faces) {
  const html = `<!doctype html>
<html><head><meta charset="utf-8"><style>${fontFaceCss()}</style></head>
<body><pre id="result">measuring</pre>
<script>
const faces = ${JSON.stringify(faces)};
const samples = {
  upper: "ABCDEFGHIJKLMNOPQRSTUVWXYZ",
  lower: "abcdefghijklmnopqrstuvwxyz",
  digits: "0123456789",
  space: "    ",
  other: ".,:;!?()[]{}%-_/&@#$*+='\\"<>|~^\`",
  emoji: "⚔❤🛡🧙📜💎🎁⭐🪙",
};
(async () => {
  const canvas = document.createElement("canvas");
  const ctx = canvas.getContext("2d");
  const fonts = {};
  for (const face of faces) {
    const weight = face.weight;
    try {
      await document.fonts.load(weight + " 100px '" + face.cssFamily + "'");
    } catch (e) {}
    ctx.font = weight + " 100px '" + face.cssFamily + "', 'DejaVu Sans', sans-serif";
    const entry = {
      family: face.cssFamily,
      rawFamily: face.rawFamily,
      weight,
    };
    for (const [kind, sample] of Object.entries(samples)) {
      const chars = Array.from(sample);
      const ratio = ctx.measureText(sample).width / (chars.length * 100);
      entry[kind] = Math.round(ratio * 100000) / 100000;
    }
    fonts[face.key] = entry;
  }
  document.getElementById("result").textContent = JSON.stringify({ fonts });
})();
</script>
</body></html>`;
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "openui-fonts-"));
  const htmlPath = path.join(tmpDir, "index.html");
  fs.writeFileSync(htmlPath, html);
  try {
    const chrome = findChrome();
    const r = spawnSync(
      chrome,
      [
        "--headless",
        "--no-sandbox",
        "--disable-gpu",
        "--disable-dev-shm-usage",
        "--allow-file-access-from-files",
        "--virtual-time-budget=3000",
        "--dump-dom",
        pathToFileURL(htmlPath).href,
      ],
      { encoding: "utf8", timeout: 60000 }
    );
    if (r.error) throw r.error;
    const dom = r.stdout || "";
    const match = /<pre id="result">([\s\S]*?)<\/pre>/.exec(dom);
    if (!match) {
      throw new Error(`Could not read font metrics from Chromium DOM:\n${dom.slice(0, 500)}\n${r.stderr || ""}`);
    }
    const decoded = match[1]
      .replace(/&lt;/g, "<")
      .replace(/&gt;/g, ">")
      .replace(/&amp;/g, "&")
      .replace(/&quot;/g, '"');
    return JSON.parse(decoded);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function main() {
  const faces = collectFaces();
  const result = measure(faces);
  const payload = {
    source: "tools/snapshot/measure-fonts.mjs",
    units: "average advance width / font size",
    fonts: result.fonts,
  };
  fs.writeFileSync(OUT_PATH, JSON.stringify(payload, null, 2) + "\n");
  const keys = Object.keys(payload.fonts);
  console.log(`Wrote ${OUT_PATH} (${keys.length} font faces)`);
  for (const key of keys) {
    const e = payload.fonts[key];
    console.log(
      `  ${key.padEnd(28)} ${e.family} ${e.weight}  upper=${e.upper} lower=${e.lower} digits=${e.digits}`
    );
  }
}

main();
