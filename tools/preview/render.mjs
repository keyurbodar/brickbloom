#!/usr/bin/env node
// Render a Roblox GUI snapshot JSON to a PNG screenshot using headless Chromium.
// Usage: node tools/preview/render.mjs <snapshot.json> <out.png> [--scale 2] [--html out.html]
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { pathToFileURL } from "node:url";
import { snapshotToHtml } from "./lib/convert.mjs";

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
  throw new Error(
    "No headless Chromium found. Set CHROME_PATH or install Playwright's Chromium under tools/preview/node_modules."
  );
}

function parseArgs(argv) {
  const positional = [];
  let scale = 1;
  let htmlOut = null;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--scale") {
      scale = Number(argv[++i]);
    } else if (a.startsWith("--scale=")) {
      scale = Number(a.slice("--scale=".length));
    } else if (a === "--html") {
      htmlOut = argv[++i];
    } else if (a.startsWith("--html=")) {
      htmlOut = a.slice("--html=".length);
    } else if (a === "-h" || a === "--help") {
      return { help: true };
    } else {
      positional.push(a);
    }
  }
  return { input: positional[0], output: positional[1], scale, htmlOut, help: false };
}

export function renderSnapshot(snapshot, outPng, { scale = 1, htmlOut = null } = {}) {
  if (!Number.isFinite(scale) || scale <= 0) throw new Error("--scale must be a positive number");
  const viewport = Array.isArray(snapshot.viewport) ? snapshot.viewport : [800, 600];
  const vw = Math.max(1, Math.round(Number(viewport[0]) || 800));
  const vh = Math.max(1, Math.round(Number(viewport[1]) || 600));
  const html = snapshotToHtml(snapshot);
  if (htmlOut) {
    fs.mkdirSync(path.dirname(path.resolve(htmlOut)), { recursive: true });
    fs.writeFileSync(htmlOut, html);
  }
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "roblox-preview-"));
  const htmlPath = path.join(tmpDir, "index.html");
  fs.writeFileSync(htmlPath, html);
  const outAbs = path.resolve(outPng);
  fs.mkdirSync(path.dirname(outAbs), { recursive: true });
  try {
    const chrome = findChrome();
    const args = [
      "--headless",
      "--no-sandbox",
      "--disable-gpu",
      "--disable-dev-shm-usage",
      "--hide-scrollbars",
      "--allow-file-access-from-files",
      "--force-device-scale-factor=" + scale,
      "--window-size=" + vw + "," + vh,
      "--virtual-time-budget=1500",
      "--screenshot=" + outAbs,
      pathToFileURL(htmlPath).href,
    ];
    const r = spawnSync(chrome, args, { encoding: "utf8", timeout: 60000 });
    if (r.error) throw r.error;
    if (!fs.existsSync(outAbs) || fs.statSync(outAbs).size === 0) {
      throw new Error(
        `Chromium did not produce ${outAbs} (status ${r.status})\n${r.stderr || ""}`
      );
    }
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(new URL(import.meta.url).pathname)) {
  const args = parseArgs(process.argv.slice(2));
  if (args.help || !args.input || !args.output) {
    console.error("Usage: node tools/preview/render.mjs <snapshot.json> <out.png> [--scale 2]");
    process.exit(args.help ? 0 : 1);
  }
  const snapshot = JSON.parse(fs.readFileSync(args.input, "utf8"));
  renderSnapshot(snapshot, args.output, { scale: args.scale, htmlOut: args.htmlOut });
  console.log(`Wrote ${path.resolve(args.output)}`);
}
