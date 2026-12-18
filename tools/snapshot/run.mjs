#!/usr/bin/env node
// Run the Lune snapshot pipeline for an OpenUI Lang program, render every JSON snapshot
// through tools/preview/render.mjs, and (with --frames) assemble a labeled contact sheet.
//
// Usage:
//   node tools/snapshot/run.mjs <file.oui> [--library real|<module path>]
//     [--host panel|full] [--device desktop|phone|tablet]
//     [--theme fantasy|scifi|cartoon|clean] [--viewport 1280x720] [--frames N]
//     --out <dir> [--scale 2]
//   node tools/snapshot/run.mjs --all [--out build/snapshot/all]
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";
import { renderSnapshot } from "../preview/render.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(HERE, "../..");
const SNAPSHOT_SCRIPT = path.join(REPO_ROOT, "tools/snapshot/snapshot.luau");
const FONT_METRICS_JSON = path.join(REPO_ROOT, "tools/snapshot/font-metrics.json");
const MEASURE_FONTS_SCRIPT = path.join(REPO_ROOT, "tools/snapshot/measure-fonts.mjs");
const EXAMPLES_DIR = path.join(REPO_ROOT, "library/examples");

const ALL_THEMES = ["fantasy", "scifi", "cartoon", "clean"];
const ALL_DEVICES = ["desktop", "phone"];
const STREAM_EXAMPLES = ["01-blacksmith-shop", "02-npc-dialogue", "06-settings-form"];
const STREAM_FRAMES = 6;

const DEVICE_VIEWPORTS = {
  desktop: [1280, 720],
  phone: [390, 844],
  tablet: [1024, 768],
};

function parseArgs(argv) {
  const positionals = [];
  const forwarded = [];
  let out = null;
  let frames = null;
  let scale = 1;
  let all = false;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--all") {
      all = true;
      continue;
    }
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
      const takesValue = ["--library", "--theme", "--viewport", "--frames", "--out", "--host", "--device"].includes(a);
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
    all,
  };
}

function forwardedValue(list, flag, fallback) {
  for (let i = 0; i < list.length; i++) {
    if (list[i] === flag && list[i + 1] !== undefined) return list[i + 1];
    if (list[i].startsWith(flag + "=")) return list[i].slice(flag.length + 1);
  }
  return fallback;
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

function lunePath() {
  if (process.env.LUNE_PATH) return process.env.LUNE_PATH;
  const p = path.join(os.homedir(), ".rokit/bin/lune");
  return fs.existsSync(p) ? p : "lune";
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

function assembleCellsSheet({ cells, outPng, cols, cellW, viewport, scale = 1 }) {
  if (cells.length === 0) return;
  const vw = Math.max(1, viewport[0]);
  const vh = Math.max(1, viewport[1]);
  const colCount = cols ?? (cells.length <= 2 ? cells.length : cells.length <= 4 ? 2 : 4);
  const rows = Math.ceil(cells.length / colCount);
  const cellH = Math.max(1, Math.round((cellW * vh) / vw));
  const labelH = 24;
  const gap = 12;
  const pad = 16;
  const sheetW = pad * 2 + colCount * cellW + (colCount - 1) * gap;
  const sheetH = pad * 2 + rows * (labelH + cellH) + (rows - 1) * gap;

  const htmlCells = [];
  for (const cell of cells) {
    const data = fs.readFileSync(cell.pngPath).toString("base64");
    htmlCells.push(
      `<div class="cell">` +
        `<div class="label">${escapeHtml(cell.label)}</div>` +
        `<img alt="${escapeHtml(cell.label)}" src="data:image/png;base64,${data}">` +
        `</div>`
    );
  }

  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>OpenUI snapshot sheet</title>
<style>
  html, body { margin: 0; padding: 0; width: ${sheetW}px; height: ${sheetH}px; overflow: hidden; background: #1b1d22; }
  body { font-family: 'DejaVu Sans', sans-serif; color: #e6e8ee; }
  .sheet { display: grid; grid-template-columns: repeat(${colCount}, ${cellW}px); gap: ${gap}px; padding: ${pad}px; box-sizing: border-box; }
  .cell { display: flex; flex-direction: column; gap: 6px; }
  .label { height: ${labelH - 6}px; line-height: ${labelH - 6}px; font-size: 13px; font-weight: 600; color: #c9d2e3; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  img { width: ${cellW}px; height: ${cellH}px; display: block; border-radius: 6px; background: #24262b; box-shadow: 0 0 0 1px rgba(255,255,255,0.08); }
</style>
</head>
<body>
<div class="sheet">${htmlCells.join("")}</div>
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

  const cols = count <= 2 ? count : count <= 4 ? 2 : 4;
  const cells = [];
  for (let i = 0; i < count; i++) {
    const [startByte, endByte] = chunkRange(programBytes, i + 1, frames ?? count);
    cells.push({
      pngPath: framePngs[i],
      label: `Chunk ${i + 1} / ${frames ?? count} · bytes ${startByte}–${endByte}`,
    });
  }
  assembleCellsSheet({
    cells,
    outPng,
    cols,
    cellW: 384,
    viewport,
    scale: scale ?? 1,
  });
}

function ensureFontMetrics() {
  if (fs.existsSync(FONT_METRICS_JSON)) return;
  console.log("Measuring theme fonts (tools/snapshot/measure-fonts.mjs)...");
  const r = spawnSync(process.execPath, [MEASURE_FONTS_SCRIPT], {
    encoding: "utf8",
    stdio: "inherit",
  });
  if (r.status !== 0) {
    throw new Error(`measure-fonts.mjs failed with status ${r.status}`);
  }
}

function runLuneSnapshot({ input, outDir, forwarded, quiet = false }) {
  fs.mkdirSync(outDir, { recursive: true });
  const lune = lunePath();
  const r = spawnSync(lune, ["run", SNAPSHOT_SCRIPT, "--", ...forwarded], {
    encoding: "utf8",
  });
  if (r.error) throw r.error;
  if (!quiet) {
    if (r.stdout) process.stdout.write(r.stdout);
    if (r.stderr) process.stderr.write(r.stderr);
  }
  if (r.status !== 0) {
    const detail = [r.stdout, r.stderr].filter(Boolean).join("\n");
    throw new Error(`snapshot.luau failed with status ${r.status}\n${detail}`);
  }
  const errors = [];
  for (const line of `${r.stdout || ""}\n${r.stderr || ""}`.split(/\r?\n/)) {
    const m = /^\[snapshot\] error: (.*)$/.exec(line);
    if (m) errors.push(m[1]);
  }
  return { stdout: r.stdout || "", stderr: r.stderr || "", errors };
}

function renderJsonToPng(jsonPath, pngPath, scale = 1) {
  const snapshot = JSON.parse(fs.readFileSync(jsonPath, "utf8"));
  renderSnapshot(snapshot, pngPath, { scale });
}

function frameJsonPathsIn(dir) {
  const out = [];
  for (const name of fs.readdirSync(dir).sort()) {
    const m = /^frame-(\d+)\.json$/.exec(name);
    if (m) out.push(path.join(dir, name));
  }
  return out;
}

function runSingle(args) {
  const outDir = path.resolve(process.cwd(), args.out);
  const result = runLuneSnapshot({
    input: args.input,
    outDir,
    forwarded: args.forwarded,
  });

  const finalJson = path.join(outDir, "final.json");
  if (!fs.existsSync(finalJson)) {
    console.error(`Missing snapshot output: ${finalJson}`);
    process.exit(1);
  }
  renderJsonToPng(finalJson, path.join(outDir, "final.png"), args.scale);

  const frameJsonPaths = frameJsonPathsIn(outDir);
  for (const json of frameJsonPaths) {
    renderJsonToPng(json, json.replace(/\.json$/, ".png"), args.scale);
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

  for (const message of result.errors) {
    console.error(`[snapshot] component error: ${message}`);
  }
  console.log(`Done. Output directory: ${outDir}`);
}

function runAll(args) {
  ensureFontMetrics();
  const libraryArg = forwardedValue(args.forwarded, "--library", "real");
  const hostArg = forwardedValue(args.forwarded, "--host", "panel");
  const baseOut = args.out
    ? path.resolve(process.cwd(), args.out)
    : path.join(REPO_ROOT, "build/snapshot/all");
  fs.mkdirSync(baseOut, { recursive: true });

  const examples = fs
    .readdirSync(EXAMPLES_DIR)
    .filter((name) => name.endsWith(".oui"))
    .sort()
    .map((file) => ({ file, path: path.join(EXAMPLES_DIR, file), name: file.slice(0, -4) }));

  const failures = [];
  const renderErrors = [];
  let finalCount = 0;

  for (const theme of ALL_THEMES) {
    for (const device of ALL_DEVICES) {
      const outDir = path.join(baseOut, theme, device);
      fs.mkdirSync(outDir, { recursive: true });
      const cells = [];
      for (const example of examples) {
        const workDir = fs.mkdtempSync(path.join(os.tmpdir(), "openui-all-"));
        const forwarded = [
          example.path,
          "--library",
          libraryArg,
          "--host",
          hostArg,
          "--theme",
          theme,
          "--device",
          device,
          "--out",
          workDir,
        ];
        try {
          const result = runLuneSnapshot({
            input: example.path,
            outDir: workDir,
            forwarded,
            quiet: true,
          });
          const snapshotPath = path.join(workDir, "final.json");
          if (!fs.existsSync(snapshotPath)) {
            throw new Error(`missing final.json for ${example.name}`);
          }
          const pngPath = path.join(outDir, `${example.name}.png`);
          renderJsonToPng(snapshotPath, pngPath, 1);
          finalCount += 1;
          cells.push({ pngPath, label: example.name });
          for (const message of result.errors) {
            renderErrors.push({ theme, device, example: example.name, message });
          }
        } catch (err) {
          failures.push({
            theme,
            device,
            example: example.name,
            message: String(err && err.message ? err.message : err),
          });
        } finally {
          fs.rmSync(workDir, { recursive: true, force: true });
        }
      }
      if (cells.length > 0) {
        const viewport = DEVICE_VIEWPORTS[device] ?? [1280, 720];
        const cellW = device === "phone" ? 220 : 384;
        assembleCellsSheet({
          cells,
          outPng: path.join(outDir, "sheet.png"),
          cols: 4,
          cellW,
          viewport,
          scale: 1,
        });
      }
      console.log(`[all] ${theme}/${device}: ${cells.length}/${examples.length} examples`);
    }
  }

  // Streaming frame sheets for three representative examples in fantasy desktop.
  const streamDir = path.join(baseOut, "streams");
  fs.mkdirSync(streamDir, { recursive: true });
  const streamSheets = [];
  for (const name of STREAM_EXAMPLES) {
    const example = examples.find((item) => item.name === name);
    if (!example) continue;
    const workDir = fs.mkdtempSync(path.join(os.tmpdir(), "openui-stream-"));
    try {
      const forwarded = [
        example.path,
        "--library",
        libraryArg,
        "--host",
        hostArg,
        "--theme",
        "fantasy",
        "--device",
        "desktop",
        "--frames",
        String(STREAM_FRAMES),
        "--out",
        workDir,
      ];
      const result = runLuneSnapshot({
        input: example.path,
        outDir: workDir,
        forwarded,
        quiet: true,
      });
      const frameJsons = frameJsonPathsIn(workDir);
      if (frameJsons.length === 0) throw new Error(`no stream frames for ${name}`);
      const framePngs = [];
      for (const jsonPath of frameJsons) {
        const pngPath = jsonPath.replace(/\.json$/, ".png");
        renderJsonToPng(jsonPath, pngPath, 1);
        framePngs.push(pngPath);
      }
      const sheetPath = path.join(streamDir, `${name}.png`);
      assembleContactSheet({
        framePngs,
        frameJsons,
        frames: STREAM_FRAMES,
        programBytes: fs.statSync(example.path).size,
        outPng: sheetPath,
        scale: 1,
      });
      streamSheets.push(sheetPath);
      for (const message of result.errors) {
        renderErrors.push({ theme: "fantasy", device: "desktop", example: `${name} (stream)`, message });
      }
    } catch (err) {
      failures.push({
        theme: "fantasy",
        device: "desktop",
        example: `${name} (stream)`,
        message: String(err && err.message ? err.message : err),
      });
    } finally {
      fs.rmSync(workDir, { recursive: true, force: true });
    }
  }

  console.log(
    `[all] wrote ${finalCount} final frames, ${ALL_THEMES.length * ALL_DEVICES.length} sheets, ${streamSheets.length} stream sheets under ${baseOut}`
  );
  if (renderErrors.length > 0) {
    const unique = [...new Set(renderErrors.map((e) => `${e.example}: ${e.message}`))];
    console.error(`[all] ${renderErrors.length} component render error(s) reported (${unique.length} unique):`);
    for (const f of renderErrors) {
      console.error(`  ${f.theme}/${f.device}/${f.example}: ${f.message}`);
    }
  }
  if (failures.length > 0) {
    console.error(`[all] ${failures.length} hard failure(s):`);
    for (const f of failures) {
      console.error(`  ${f.theme}/${f.device}/${f.example}: ${f.message}`);
    }
    process.exit(1);
  }
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.all) {
    runAll(args);
    return;
  }
  if (!args.input || !args.out) {
    console.error(
      "Usage: node tools/snapshot/run.mjs <file.oui> [--library real|<module path>] " +
        "[--host panel|full] [--device desktop|phone|tablet] " +
        "[--theme fantasy|scifi|cartoon|clean] [--viewport 1280x720] [--frames N] --out <dir> [--scale 2]\n" +
        "       node tools/snapshot/run.mjs --all [--out build/snapshot/all]"
    );
    process.exit(1);
  }
  ensureFontMetrics();
  runSingle(args);
}

main();
