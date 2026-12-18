#!/usr/bin/env node
// Run the Lune snapshot pipeline for an OpenUI Lang program, render every JSON snapshot
// through tools/preview/render.mjs, and (with --frames) assemble a labeled contact sheet.
//
// Usage:
//   node tools/snapshot/run.mjs <file.oui> --library <module path>
//     [--theme fantasy|scifi|cartoon|clean] [--viewport 1280x720] [--frames N]
//     --out <dir> [--scale 2]
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(HERE, "../..");

function parseArgs(argv) {
  const positionals = [];
  const forwarded = [];
  let out = null;
  let frames = null;
  let scale = 1;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--scale") {
      scale = Number(argv[++i]);
      continue;
    }
    if (a.startsWith("--scale=")) {
      scale = Number(a.slice("--scale=".length));
      continue;
    }
    if (a === "--out") {
      out = argv[i + 1];
    } else if (a.startsWith("--out=")) {
      out = a.slice("--out=".length);
    } else if (a === "--frames") {
      frames = Number(argv[i + 1]);
    } else if (a.startsWith("--frames=")) {
      frames = Number(a.slice("--frames=".length));
    }
    if (a.startsWith("--") && !a.includes("=")) {
      const takesValue = ["--library", "--theme", "--viewport", "--frames", "--out"].includes(a);
      forwarded.push(a);
      if (takesValue && argv[i + 1] !== undefined) {
        forwarded.push(argv[++i]);
      }
    } else if (a.startsWith("-")) {
      forwarded.push(a);
    } else {
      positionals.push(a);
      forwarded.push(a);
    }
  }
  return {
    input: positionals[0] ?? null,
    out,
    frames: Number.isFinite(frames) && frames > 0 ? frames : null,
    scale: Number.isFinite(scale) && scale > 0 ? scale : 1,
    forwarded,
  };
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
    "No headless Chromium found. Set CHROME_PATH or install Playwright's Chromium."
  );
}

function escapeHtml(s) {
  return String(s ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function chunkRange(totalBytes, index, count) {
  const start = Math.floor(((index - 1) * totalBytes) / count) + 1;
  const end = Math.floor((index * totalBytes) / count);
  return [start, Math.max(start - 1, end)];
}

function assembleContactSheet({ framePngs, frameJsons, frames, programBytes, outPng, scale }) {
  const count = framePngs.length;
  if (count === 0) return;

  let viewport = [1280, 720];
  try {
    const first = JSON.parse(fs.readFileSync(frameJsons[0], "utf8"));
    if (Array.isArray(first.viewport) && first.viewport.length >= 2) {
      viewport = first.viewport.map(Number);
    }
  } catch {
    // fall back to 1280x720
  }
  const vw = Math.max(1, viewport[0]);
  const vh = Math.max(1, viewport[1]);

  const cols = count <= 2 ? count : count <= 4 ? 2 : 4;
  const rows = Math.ceil(count / cols);
  const cellW = 384;
  const cellH = Math.max(1, Math.round((cellW * vh) / vw));
  const labelH = 24;
  const gap = 12;
  const pad = 16;
  const sheetW = pad * 2 + cols * cellW + (cols - 1) * gap;
  const sheetH = pad * 2 + rows * (labelH + cellH) + (rows - 1) * gap;

  const cells = [];
  for (let i = 0; i < count; i++) {
    const data = fs.readFileSync(framePngs[i]).toString("base64");
    const [startByte, endByte] = chunkRange(programBytes, i + 1, frames ?? count);
    const label = `Chunk ${i + 1} / ${frames ?? count} · bytes ${startByte}–${endByte}`;
    cells.push(
      `<div class="cell">` +
        `<div class="label">${escapeHtml(label)}</div>` +
        `<img alt="${escapeHtml(label)}" src="data:image/png;base64,${data}">` +
        `</div>`
    );
  }

  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>OpenUI streaming frames</title>
<style>
  html, body { margin: 0; padding: 0; width: ${sheetW}px; height: ${sheetH}px; overflow: hidden; background: #1b1d22; }
  body { font-family: 'DejaVu Sans', sans-serif; color: #e6e8ee; }
  .sheet { display: grid; grid-template-columns: repeat(${cols}, ${cellW}px); gap: ${gap}px; padding: ${pad}px; box-sizing: border-box; }
  .cell { display: flex; flex-direction: column; gap: 6px; }
  .label { height: ${labelH - 6}px; line-height: ${labelH - 6}px; font-size: 13px; font-weight: 600; color: #c9d2e3; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  img { width: ${cellW}px; height: ${cellH}px; display: block; border-radius: 6px; background: #24262b; box-shadow: 0 0 0 1px rgba(255,255,255,0.08); }
</style>
</head>
<body>
<div class="sheet">${cells.join("")}</div>
</body>
</html>
`;

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "openui-frames-"));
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
      "--window-size=" + sheetW + "," + sheetH,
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

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.input || !args.out) {
    console.error(
      "Usage: node tools/snapshot/run.mjs <file.oui> --library <module path> " +
        "[--theme fantasy|scifi|cartoon|clean] [--viewport 1280x720] [--frames N] --out <dir> [--scale 2]"
    );
    process.exit(1);
  }

  const lune = process.env.LUNE_PATH
    ? process.env.LUNE_PATH
    : (() => {
        const p = path.join(os.homedir(), ".rokit/bin/lune");
        return fs.existsSync(p) ? p : "lune";
      })();

  const snapshotScript = path.join(REPO_ROOT, "tools/snapshot/snapshot.luau");
  const luneRun = spawnSync(lune, ["run", snapshotScript, "--", ...args.forwarded], {
    encoding: "utf8",
    stdio: "inherit",
  });
  if (luneRun.status !== 0) {
    console.error(`snapshot.luau failed with status ${luneRun.status}`);
    process.exit(luneRun.status ?? 1);
  }

  const outDir = path.resolve(process.cwd(), args.out);
  const renderScript = path.join(REPO_ROOT, "tools/preview/render.mjs");

  const finalJson = path.join(outDir, "final.json");
  if (!fs.existsSync(finalJson)) {
    console.error(`Missing snapshot output: ${finalJson}`);
    process.exit(1);
  }
  const pngsToRender = [{ json: finalJson, png: path.join(outDir, "final.png") }];

  const frameJsonPaths = [];
  for (const name of fs.readdirSync(outDir).sort()) {
    const m = /^frame-(\d+)\.json$/.exec(name);
    if (m) {
      const json = path.join(outDir, name);
      frameJsonPaths.push(json);
      pngsToRender.push({
        json,
        png: path.join(outDir, name.replace(/\.json$/, ".png")),
      });
    }
  }

  for (const item of pngsToRender) {
    const r = spawnSync(
      process.execPath,
      [renderScript, item.json, item.png, "--scale", String(args.scale)],
      { encoding: "utf8", stdio: "inherit" }
    );
    if (r.status !== 0) {
      console.error(`render.mjs failed for ${item.json} (status ${r.status})`);
      process.exit(r.status ?? 1);
    }
  }

  if (frameJsonPaths.length > 0) {
    const framePngs = frameJsonPaths.map((p) => p.replace(/\.json$/, ".png"));
    const programBytes = fs.statSync(path.resolve(process.cwd(), args.input)).size;
    const frameCount = args.frames ?? frameJsonPaths.length;
    const sheetPath = path.join(outDir, "frames.png");
    assembleContactSheet({
      framePngs,
      frameJsons: frameJsonPaths,
      frames: frameCount,
      programBytes,
      outPng: sheetPath,
      scale: 1,
    });
    console.log(`Wrote ${path.resolve(sheetPath)}`);
  }

  console.log(`Done. Output directory: ${outDir}`);
}

main();
