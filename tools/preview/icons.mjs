#!/usr/bin/env node
// Render every built-in Brickbloom icon from icons-data.luau into one PNG grid.
// Usage: node tools/preview/icons.mjs [out.png]
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const DATA_FILE = path.join(ROOT, "src/OpenUI/components/icons-data.luau");
const OUT_FILE = path.resolve(process.argv[2] || path.join(ROOT, "build/icons.png"));

const ICON_ORDER = [
  "coin",
  "gem",
  "sword",
  "shield",
  "heart",
  "star",
  "bolt",
  "clock",
  "check",
  "close",
  "plus",
  "minus",
  "chevron_left",
  "chevron_right",
  "chevron_down",
  "lock",
  "gift",
  "scroll",
  "hammer",
  "bag",
  "trophy",
  "gear",
  "info",
  "warning",
];

function findLune() {
  const local = path.join(os.homedir(), ".rokit/bin/lune");
  if (fs.existsSync(local)) return local;
  return "lune";
}

function loadIcons() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "brickbloom-icons-"));
  try {
    let rel = path.relative(tmpDir, DATA_FILE.replace(/\.luau$/, "")).split(path.sep).join("/");
    if (!rel.startsWith(".")) rel = "./" + rel;
    const script = [
      'local serde = require("@lune/serde")',
      `local Icons = require(${JSON.stringify(rel)})`,
      'print(serde.encode("json", Icons))',
      "",
    ].join("\n");
    const scriptPath = path.join(tmpDir, "dump.luau");
    fs.writeFileSync(scriptPath, script);
    const result = spawnSync(findLune(), ["run", scriptPath], { encoding: "utf8" });
    if (result.error) throw result.error;
    if (result.status !== 0) {
      throw new Error(`Lune failed to dump icons-data.luau:\n${result.stderr || result.stdout}`);
    }
    return JSON.parse(result.stdout);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function fmt(n) {
  return Number(Number(n).toFixed(3)).toString();
}

function svgPath(pathData) {
  const pts = pathData.points;
  if (!Array.isArray(pts) || pts.length === 0) return "";
  const segment = (a, b) => {
    const c1x = a[0] + (a[4] || 0);
    const c1y = a[1] + (a[5] || 0);
    const c2x = b[0] + (b[2] || 0);
    const c2y = b[1] + (b[3] || 0);
    return [
      "C",
      fmt(c1x),
      fmt(c1y),
      fmt(c2x),
      fmt(c2y),
      fmt(b[0]),
      fmt(b[1]),
    ].join(" ");
  };
  const parts = [`M ${fmt(pts[0][0])} ${fmt(pts[0][1])}`];
  for (let i = 1; i < pts.length; i++) parts.push(segment(pts[i - 1], pts[i]));
  if (pathData.closed) {
    parts.push(segment(pts[pts.length - 1], pts[0]));
    parts.push("Z");
  }
  return parts.join(" ");
}

function iconSvg(icon) {
  const paths = icon
    .map((p) => `<path d="${svgPath(p)}" />`)
    .join("");
  return `<svg viewBox="0 0 24 24" width="68" height="68" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${paths}</svg>`;
}

function buildHtml(icons) {
  const tiles = ICON_ORDER.map((name) => {
    const icon = icons[name];
    if (!icon) throw new Error(`Missing icon data for ${name}`);
    return `<div class="tile"><div class="icon">${iconSvg(icon)}</div><div class="label">${name}</div></div>`;
  }).join("\n");
  return `<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  * { box-sizing: border-box; }
  html, body { margin: 0; padding: 0; background: #151724; }
  body { width: 964px; height: 660px; padding: 24px; font-family: sans-serif; }
  .grid { display: grid; grid-template-columns: repeat(6, 140px); grid-template-rows: repeat(4, 140px); gap: 12px; }
  .tile {
    display: flex; flex-direction: column; align-items: center; justify-content: center;
    gap: 9px; width: 140px; height: 140px; border-radius: 16px;
    background: #202438; border: 1px solid #303651; color: #f6e8c3;
  }
  .icon { width: 68px; height: 68px; display: flex; align-items: center; justify-content: center; }
  .label { font-size: 12px; letter-spacing: 0.02em; color: #aeb7d3; }
</style>
</head>
<body>
<div class="grid">
${tiles}
</div>
</body>
</html>`;
}

function findChrome() {
  const candidates = [];
  if (process.env.CHROME_PATH) candidates.push(process.env.CHROME_PATH);
  const home = os.homedir();
  const pwCache = path.join(home, ".cache", "ms-playwright");
  if (fs.existsSync(pwCache)) {
    for (const entry of fs.readdirSync(pwCache).sort().reverse()) {
      if (!entry.startsWith("chromium")) continue;
      const base = path.join(pwCache, entry);
      for (const rel of [
        "chrome-headless-shell-linux64/chrome-headless-shell",
        "chrome-linux/chrome",
        "chrome-linux64/chrome",
        "chrome-headless-shell-linux64/headless_shell",
      ]) {
        candidates.push(path.join(base, rel));
      }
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

function main() {
  const icons = loadIcons();
  const html = buildHtml(icons);
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "brickbloom-icons-html-"));
  const htmlPath = path.join(tmpDir, "icons.html");
  fs.writeFileSync(htmlPath, html);
  fs.mkdirSync(path.dirname(OUT_FILE), { recursive: true });
  try {
    const chrome = findChrome();
    const args = [
      "--headless",
      "--no-sandbox",
      "--disable-gpu",
      "--disable-dev-shm-usage",
      "--hide-scrollbars",
      "--allow-file-access-from-files",
      "--force-device-scale-factor=2",
      "--window-size=964,660",
      "--virtual-time-budget=1500",
      "--screenshot=" + OUT_FILE,
      pathToFileURL(htmlPath).href,
    ];
    const r = spawnSync(chrome, args, { encoding: "utf8", timeout: 60000 });
    if (r.error) throw r.error;
    if (!fs.existsSync(OUT_FILE) || fs.statSync(OUT_FILE).size === 0) {
      throw new Error(`Chromium did not produce ${OUT_FILE} (status ${r.status})\n${r.stderr || ""}`);
    }
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
  console.log(`Wrote ${OUT_FILE}`);
}

main();
