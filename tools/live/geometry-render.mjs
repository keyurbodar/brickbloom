#!/usr/bin/env node
// Render live engine geometry JSON into absolutely positioned HTML, screenshot
// each example with headless Chromium, and assemble per-theme/device contact sheets.
//
// Every node is placed at its real engine AbsolutePosition/AbsoluteSize (nested
// coordinates are the engine absolute positions minus the parent's). No browser
// layout (flex/grid/auto sizing) participates in positioning. Clipping comes from
// ancestor ClipsDescendants; text uses the engine TextSize/FontFace/alignment and
// the preview webfont mapping; rbxassetid images become neutral labeled placeholders.
//
// Usage:
//   node tools/live/geometry-render.mjs [--only <example-substring>]
//     [--theme fantasy|scifi|cartoon|clean] [--device desktop|phone]
//     [--in <dir>]
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";
import { fontFaceCss, fontFamily, gradientCss, renderRichText } from "../preview/lib/convert.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(HERE, "../..");
const DEFAULT_IN = path.join(REPO_ROOT, "build/live-geometry");
const ALL_THEMES = ["fantasy", "scifi", "cartoon", "clean"];
const ALL_DEVICES = ["desktop", "phone"];
const ALL_VIEWPORTS = {
	desktop: [1280, 720],
	phone: [844, 390],
};
const TEXT_CLASSES = new Set(["TextLabel", "TextButton", "TextBox"]);
const IMAGE_CLASSES = new Set(["ImageLabel", "ImageButton"]);
const FRAME_BG_CLASSES = new Set(["Frame", "ScrollingFrame", "CanvasGroup", "VideoFrame", "ViewportFrame"]);

// Browser-measured average advance ratios (tools/snapshot/font-metrics.json). The
// headless Luau Execution engine lays text out with its fallback (Source Sans 3)
// metrics while preserving FontFace, so we compress text horizontally to match the
// engine box/wrapping instead of letting the mapped webfont overflow it.
const FONT_METRICS_PATH = path.join(REPO_ROOT, "tools/snapshot/font-metrics.json");
const FONT_METRICS = fs.existsSync(FONT_METRICS_PATH)
	? JSON.parse(fs.readFileSync(FONT_METRICS_PATH, "utf8")).fonts || {}
	: {};
const FALLBACK_METRICS = FONT_METRICS._fallback || {
	upper: 0.56731,
	lower: 0.47385,
	digits: 0.5,
	space: 0.2,
	other: 0.41419,
	emoji: 1.13715,
};
const EMOJI_RE = /\p{Extended_Pictographic}/u;

function browserMetricsFor(node) {
	const ff = node.FontFace;
	if (!ff || !ff.Family) return FALLBACK_METRICS;
	const base = String(ff.Family)
		.split(/[\\/]/)
		.pop()
		.replace(/\.json$/i, "")
		.replace(/[^A-Za-z0-9]/g, "")
		.toLowerCase();
	const weight = Math.round(num(Number(ff.Weight), 400));
	return (
		FONT_METRICS[`${base}|${weight}`] ||
		FONT_METRICS[`${base}|400`] ||
		FALLBACK_METRICS
	);
}

function estimatedAdvance(text, metrics) {
	let total = 0;
	for (const ch of Array.from(String(text))) {
		const cp = ch.codePointAt(0);
		if (cp === 0xfe0f || cp === 0x200d || cp === 0x200b || ch === "\n" || ch === "\r") continue;
		if (EMOJI_RE.test(ch)) total += num(Number(metrics.emoji), 1.1);
		else if (ch === " " || ch === "\t") total += num(Number(metrics.space), 0.2);
		else if (ch >= "A" && ch <= "Z") total += num(Number(metrics.upper), 0.57);
		else if (ch >= "a" && ch <= "z") total += num(Number(metrics.lower), 0.48);
		else if (ch >= "0" && ch <= "9") total += num(Number(metrics.digits), 0.5);
		else total += num(Number(metrics.other), 0.42);
	}
	return total;
}

function textScaleX(node, text) {
	const browserWidth = estimatedAdvance(text, browserMetricsFor(node));
	if (!(browserWidth > 0)) return 1;
	const engineWidth = estimatedAdvance(text, FALLBACK_METRICS);
	const factor = engineWidth / browserWidth;
	if (!Number.isFinite(factor)) return 1;
	return clamp(factor, 0.5, 1);
}

function usage() {
	return (
		"Usage: node tools/live/geometry-render.mjs [--only <example-substring>] " +
		"[--theme fantasy|scifi|cartoon|clean] [--device desktop|phone] [--in <dir>]"
	);
}

function parseArgs(argv) {
	const args = { only: null, theme: null, device: null, input: DEFAULT_IN, help: false };
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		if (a === "-h" || a === "--help") {
			args.help = true;
			continue;
		}
		const eq = a.indexOf("=");
		const flag = eq >= 0 ? a.slice(0, eq) : a;
		const inline = eq >= 0 ? a.slice(eq + 1) : null;
		const value = () => {
			if (inline !== null) return inline;
			if (i + 1 >= argv.length) throw new Error(`Missing value for ${flag}`);
			return argv[++i];
		};
		if (flag === "--only") args.only = value();
		else if (flag === "--theme") args.theme = value();
		else if (flag === "--device") args.device = value();
		else if (flag === "--in") args.input = path.resolve(process.cwd(), value());
		// Accept and ignore --version so geometry and render CLIs share flags.
		else if (flag === "--version") value();
		else throw new Error(`Unknown argument: ${a}`);
	}
	if (args.theme !== null && !ALL_THEMES.includes(args.theme)) {
		throw new Error(`--theme must be one of ${ALL_THEMES.join(", ")}`);
	}
	if (args.device !== null && !ALL_DEVICES.includes(args.device)) {
		throw new Error(`--device must be one of ${ALL_DEVICES.join(", ")}`);
	}
	return args;
}

function escapeHtml(s) {
	return String(s ?? "")
		.replace(/&/g, "&amp;")
		.replace(/</g, "&lt;")
		.replace(/>/g, "&gt;")
		.replace(/"/g, "&quot;");
}

function esc(s) {
	return escapeHtml(s);
}

function clamp(n, lo, hi) {
	return Math.min(hi, Math.max(lo, n));
}

function num(v, fallback) {
	return typeof v === "number" && Number.isFinite(v) ? v : fallback;
}

function round1(n) {
	return Math.round(n * 10) / 10;
}

function rgbArray(c, fallback = [255, 255, 255]) {
	if (Array.isArray(c) && c.length >= 3) {
		return [
			clamp(num(Number(c[0]), fallback[0]), 0, 255),
			clamp(num(Number(c[1]), fallback[1]), 0, 255),
			clamp(num(Number(c[2]), fallback[2]), 0, 255),
		];
	}
	return fallback;
}

function rgba(c, alpha = 1, fallback) {
	const [r, g, b] = rgbArray(c, fallback);
	return `rgba(${Math.round(r)}, ${Math.round(g)}, ${Math.round(b)}, ${clamp(alpha, 0, 1)})`;
}

function styleDecl(styles) {
	return Object.entries(styles)
		.filter(([, v]) => v !== undefined && v !== null && v !== "")
		.map(([k, v]) => `${k}:${v}`)
		.join(";");
}

function fontInfo(node) {
	const ff = node.FontFace;
	if (ff && typeof ff === "object") {
		return {
			family: fontFamily(ff.Family),
			weight: clamp(num(Number(ff.Weight), 400), 100, 900),
			style: String(ff.Style || "Normal").toLowerCase().includes("italic") ? "italic" : "normal",
		};
	}
	return { family: "Source Sans 3", weight: 400, style: "normal" };
}

// Runs in the page once webfonts load: scale each label so its one-line width
// equals the engine's, and widen its wrap box by the same factor so line breaks
// land where the engine put them.
const FIT_SCRIPT = `
document.fonts.ready.then(() => {
	const ctx = document.createElement("canvas").getContext("2d");
	for (const el of document.querySelectorAll("[data-nw]")) {
		ctx.font = el.dataset.font;
		let widest = 0;
		for (const line of el.dataset.text.split("\\n")) widest = Math.max(widest, ctx.measureText(line).width);
		if (!(widest > 0)) continue;
		const scale = Math.min(1.6, Math.max(0.4, Number(el.dataset.nw) / widest));
		const box = Number(el.dataset.bw);
		if (box > 0) el.style.width = (box / scale) + "px";
		el.style.transform = "scaleX(" + scale + ")";
	}
	document.body.dataset.fitted = "1";
});
`;

function renderTextBlock(node, textStroke, boxW, boxH) {
	const raw = node.ContentText != null ? String(node.ContentText) : "";
	const textTransparency = clamp(num(Number(node.TextTransparency), 0), 0, 1);
	if (raw === "" || textTransparency >= 1) return null;
	const content = node.RichText === true ? renderRichText(raw) : esc(raw);
	const fi = fontInfo(node);
	let textSize = num(Number(node.TextSize), 0);
	const bounds = Array.isArray(node.TextBounds) ? node.TextBounds : null;
	if (node.TextScaled === true && bounds && bounds[0] > 0 && bounds[1] > 0) {
		// TextScaled labels (icons/emoji) often report TextSize 0; estimate from the
		// engine-measured TextBounds box instead.
		const oneLine = !String(raw).includes("\n");
		const bw = Math.max(1, num(Number(bounds[0]), 0));
		const bh = Math.max(1, num(Number(bounds[1]), 0));
		if (!(textSize > 0)) {
			const chars = Math.max(1, Array.from(String(raw)).length);
			textSize = oneLine ? Math.min(bh / 1.05, bw / Math.max(1, chars * 0.62)) : bh / 1.1;
		}
	}
	if (!(textSize > 0)) textSize = 14;
	const color = rgba(node.TextColor3 || [0, 0, 0], 1 - textTransparency);
	const xAlign = String(node.TextXAlignment || "Left");
	const yAlign = String(node.TextYAlignment || "Top");
	const justify = yAlign === "Center" ? "center" : yAlign === "Bottom" ? "flex-end" : "flex-start";
	const hAlign = xAlign === "Center" ? "center" : xAlign === "Right" ? "right" : "left";
	const flexAlign = hAlign === "center" ? "center" : hAlign === "right" ? "flex-end" : "flex-start";
	const wrapped = node.TextWrapped === true;
	const truncate = String(node.TextTruncate || "None");
	let whiteSpace = wrapped ? "pre-wrap" : "pre";
	let overflowWrap = wrapped ? "break-word" : "normal";
	let textOverflow;
	if (!wrapped && truncate === "AtEnd") {
		whiteSpace = "nowrap";
		textOverflow = "ellipsis";
	}
	const lineHeightRaw = Number(node.LineHeight);
	const lineHeight = Number.isFinite(lineHeightRaw) && lineHeightRaw > 0 ? lineHeightRaw : 1.15;
	// With NaturalWidth (the engine's one-line width in the real font) the page
	// scales each label exactly after its webfont loads; see FIT_SCRIPT.
	const natural = Number(node.NaturalWidth);
	const exact = Number.isFinite(natural) && natural > 0;
	const scaleX = exact ? 1 : textScaleX(node, raw);
	const innerWidth = boxW > 0 ? boxW / scaleX : undefined;
	const outer = {
		position: "absolute",
		inset: "0",
		display: "flex",
		"flex-direction": "column",
		"justify-content": justify,
		"align-items": flexAlign,
		overflow: "hidden",
	};
	const inner = {
		width: innerWidth !== undefined ? `${round1(innerWidth)}px` : "100%",
		"flex": "0 0 auto",
		"box-sizing": "border-box",
		overflow: "hidden",
		"font-family": `'${fi.family}', 'DejaVu Sans', 'Noto Color Emoji', sans-serif`,
		"font-weight": String(fi.weight),
		"font-style": fi.style,
		"font-size": `${round1(textSize)}px`,
		"line-height": String(lineHeight),
		color,
		"text-align": hAlign,
		"white-space": whiteSpace,
		"overflow-wrap": overflowWrap,
		transform: scaleX !== 1 ? `scaleX(${round1(scaleX * 1000) / 1000})` : undefined,
		"transform-origin": `${hAlign === "center" ? "center" : hAlign === "right" ? "right" : "left"} center`,
	};
	if (textOverflow) inner["text-overflow"] = textOverflow;
	if (textStroke) {
		inner["-webkit-text-stroke"] = textStroke;
		inner["paint-order"] = "stroke fill";
	}
	const fit = exact
		? ` data-nw="${round1(natural)}" data-bw="${round1(boxW)}" data-font="${esc(`${fi.style} ${fi.weight} ${round1(textSize)}px '${fi.family}', 'DejaVu Sans', 'Noto Color Emoji', sans-serif`)}" data-text="${esc(raw)}"`
		: "";
	return `<div style="${styleDecl(outer)}"><div${fit} style="${styleDecl(inner)}"><div style="width:100%;white-space:inherit;overflow-wrap:inherit;text-overflow:inherit;">${content}</div></div></div>`;
}

function renderImagePlaceholder(node) {
	const img = node.Image != null ? String(node.Image) : "";
	const tr = clamp(num(Number(node.ImageTransparency), 0), 0, 1);
	if (img === "" || tr >= 1) return null;
	const label = img.length > 34 ? `${img.slice(0, 31)}...` : img;
	const ph = {
		position: "absolute",
		inset: "0",
		display: "flex",
		"align-items": "center",
		"justify-content": "center",
		overflow: "hidden",
		"background-color": "#3a3f4a",
		"background-image": "repeating-conic-gradient(#4a505c 0% 25%, #343943 0% 50%)",
		"background-size": "20px 20px",
	};
	if (tr > 0) ph.opacity = String(1 - tr);
	const badge = {
		"font-family": "'Roboto Mono', monospace",
		"font-size": "10px",
		"line-height": "1.2",
		color: "rgba(255,255,255,0.85)",
		background: "rgba(0,0,0,0.55)",
		padding: "2px 5px",
		"border-radius": "4px",
		"max-width": "88%",
		overflow: "hidden",
		"text-overflow": "ellipsis",
		"white-space": "nowrap",
	};
	return `<div style="${styleDecl(ph)}"><span style="${styleDecl(badge)}">${esc(label)}</span></div>`;
}

function renderNode(node, parentAbs) {
	const pos = Array.isArray(node.AbsolutePosition) ? node.AbsolutePosition : [0, 0];
	const size = Array.isArray(node.AbsoluteSize) ? node.AbsoluteSize : [0, 0];
	const x = num(Number(pos[0]), 0);
	const y = num(Number(pos[1]), 0);
	const w = Math.max(0, num(Number(size[0]), 0));
	const h = Math.max(0, num(Number(size[1]), 0));
	const cls = String(node.class || "Frame");
	const relX = x - parentAbs[0];
	const relY = y - parentAbs[1];
	const styles = {
		position: "absolute",
		left: `${round1(relX)}px`,
		top: `${round1(relY)}px`,
		width: `${round1(w)}px`,
		height: `${round1(h)}px`,
		"box-sizing": "border-box",
		"z-index": String(Math.round(num(Number(node.ZIndex), 1))),
	};

	const bg = Array.isArray(node.BackgroundColor3) ? node.BackgroundColor3 : [163, 162, 165];
	const bgT = clamp(num(Number(node.BackgroundTransparency), 0), 0, 1);
	if (bgT < 1 && !(node.class === "ScreenGui" || node.class === "LayerCollector")) {
		if (node.UIGradient && node.UIGradient.Enabled !== false) {
			styles["background-image"] = gradientCss({ props: node.UIGradient }, bg, bgT);
			styles["background-color"] = "transparent";
		} else {
			styles["background-color"] = rgba(bg, 1 - bgT);
		}
	}

	if (node.UICorner !== undefined && node.UICorner !== null) {
		const radius = Math.max(0, num(Number(node.UICorner), 0));
		if (radius > 0) styles["border-radius"] = `${round1(radius)}px`;
	}

	let textStroke;
	const shadows = [];
	if (node.UIStroke && node.UIStroke.Enabled !== false) {
		const sp = node.UIStroke;
		const thickness = Math.max(0, num(Number(sp.Thickness), 0));
		const transparency = clamp(num(Number(sp.Transparency), 0), 0, 1);
		if (thickness > 0 && transparency < 1) {
			const color = rgba(sp.Color || [0, 0, 0], 1 - transparency);
			if (String(sp.ApplyStrokeMode || "Border") === "Contextual" && TEXT_CLASSES.has(cls)) {
				textStroke = `${Math.min(thickness, 4)}px ${color}`;
			} else {
				shadows.push(`inset 0 0 0 ${round1(thickness)}px ${color}`);
			}
		}
	}
	if (shadows.length > 0) styles["box-shadow"] = shadows.join(", ");

	if (node.ClipsDescendants === true || cls === "ScrollingFrame" || cls === "CanvasGroup") {
		styles.overflow = "hidden";
	}

	const inner = [];
	if (TEXT_CLASSES.has(cls)) {
		const textHtml = renderTextBlock(node, textStroke, w, h);
		if (textHtml) inner.push(textHtml);
	}
	if (IMAGE_CLASSES.has(cls)) {
		const imageHtml = renderImagePlaceholder(node);
		if (imageHtml) inner.push(imageHtml);
	}
	for (const child of Array.isArray(node.children) ? node.children : []) {
		inner.push(renderNode(child, [x, y]));
	}

	const attrs = [
		`class="gui gui-${esc(cls)}"`,
		`data-class="${esc(cls)}"`,
		`data-name="${esc(node.name || "")}"`,
	].join(" ");
	return `<div ${attrs} style="${styleDecl(styles)}">${inner.join("")}</div>`;
}

function geometryToHtml(geom) {
	const viewport = Array.isArray(geom.viewport) ? geom.viewport : [1280, 720];
	const vw = Math.max(1, Math.round(num(Number(viewport[0]), 1280)));
	const vh = Math.max(1, Math.round(num(Number(viewport[1]), 720)));
	if (!geom.root) throw new Error("geometry JSON has no root");
	const body = renderNode(geom.root, [0, 0]);
	return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=${vw}, initial-scale=1">
<title>${esc((geom.example || "OpenUI") + " live geometry")}</title>
<style>
${fontFaceCss()}
html, body { margin: 0; padding: 0; width: ${vw}px; height: ${vh}px; overflow: hidden; }
body { background: #24262b; position: relative; }
.gui { position: absolute; box-sizing: border-box; }
</style>
</head>
<body>
${body}
<script>${FIT_SCRIPT}</script>
</body>
</html>
`;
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
	throw new Error("No headless Chromium found. Set CHROME_PATH or install Playwright's Chromium.");
}

function screenshotHtml(html, outPng, viewport, scale = 1) {
	const vw = Math.max(1, Math.round(viewport[0]));
	const vh = Math.max(1, Math.round(viewport[1]));
	const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "openui-live-geometry-"));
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
			"--virtual-time-budget=2500",
			"--screenshot=" + outAbs,
			pathToFileURL(htmlPath).href,
		];
		const r = spawnSync(chrome, args, { encoding: "utf8", timeout: 60000 });
		if (r.error) throw r.error;
		if (!fs.existsSync(outAbs) || fs.statSync(outAbs).size === 0) {
			throw new Error(
				`Chromium did not produce ${outAbs} (status ${r.status})\n${r.stderr || ""}`,
			);
		}
	} finally {
		fs.rmSync(tmpDir, { recursive: true, force: true });
	}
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
				`</div>`,
		);
	}

	const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>OpenUI live geometry sheet</title>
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

	const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "openui-live-sheet-"));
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
			"--virtual-time-budget=2000",
			"--screenshot=" + outAbs,
			pathToFileURL(htmlPath).href,
		];
		const r = spawnSync(chrome, args, { encoding: "utf8", timeout: 60000 });
		if (r.error) throw r.error;
		if (!fs.existsSync(outAbs) || fs.statSync(outAbs).size === 0) {
			throw new Error(
				`Chromium did not produce ${outAbs} (status ${r.status})\n${r.stderr || ""}`,
			);
		}
	} finally {
		fs.rmSync(tmpDir, { recursive: true, force: true });
	}
}

function main() {
	let args;
	try {
		args = parseArgs(process.argv.slice(2));
	} catch (err) {
		console.error(err.message);
		console.error(usage());
		process.exit(1);
	}
	if (args.help) {
		console.log(usage());
		return;
	}
	const inRoot = args.input;
	const sheetsDir = path.join(inRoot, "sheets");
	const themes = args.theme ? [args.theme] : ALL_THEMES;
	const devices = args.device ? [args.device] : ALL_DEVICES;
	let rendered = 0;
	let skippedErrors = 0;
	const failures = [];

	for (const theme of themes) {
		for (const device of devices) {
			const dir = path.join(inRoot, theme, device);
			if (!fs.existsSync(dir)) continue;
			const files = fs
				.readdirSync(dir)
				.filter((f) => f.endsWith(".json"))
				.sort();
			const cells = [];
			for (const file of files) {
				const example = file.slice(0, -5);
				if (args.only !== null && !example.includes(args.only)) continue;
				const jsonPath = path.join(dir, file);
				let geom;
				try {
					geom = JSON.parse(fs.readFileSync(jsonPath, "utf8"));
				} catch (err) {
					failures.push({ theme, device, example, message: `bad JSON: ${err.message}` });
					continue;
				}
				if (geom.error) {
					skippedErrors += 1;
					console.error(`[render] skip ${theme}/${device}/${example}: engine error: ${geom.error}`);
					continue;
				}
				try {
					const pngPath = path.join(dir, `${example}.png`);
					const html = geometryToHtml(geom);
					const viewport = Array.isArray(geom.viewport) ? geom.viewport : ALL_VIEWPORTS[device] || [1280, 720];
					screenshotHtml(html, pngPath, viewport);
					cells.push({ pngPath, label: example });
					rendered += 1;
				} catch (err) {
					failures.push({ theme, device, example, message: String(err?.message || err) });
				}
			}
			if (cells.length > 0) {
				const viewport = ALL_VIEWPORTS[device] || [1280, 720];
				const sheetPath = path.join(sheetsDir, `${theme}-${device}.png`);
				assembleCellsSheet({
					cells,
					outPng: sheetPath,
					cols: 4,
					cellW: 384,
					viewport,
					scale: 1,
				});
				console.log(`[render] ${theme}/${device}: ${cells.length} tile(s) -> ${sheetPath}`);
			}
		}
	}
	console.log(
		`[render] wrote ${rendered} PNG(s)${skippedErrors ? `, skipped ${skippedErrors} engine-error JSON(s)` : ""}`,
	);
	if (failures.length > 0) {
		console.error(`[render] ${failures.length} failure(s):`);
		for (const f of failures) console.error(`  ${f.theme}/${f.device}/${f.example}: ${f.message}`);
		process.exit(1);
	}
}

main();
