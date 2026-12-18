// Snapshot (Roblox GUI tree after layout) -> standalone HTML preview.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const PREVIEW_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
export const FONTS_DIR = path.join(PREVIEW_DIR, "fonts");

const FONT_MAP = {
  gothamssm: "Montserrat",
  gotham: "Montserrat",
  montserrat: "Montserrat",
  buildersans: "Inter",
  inter: "Inter",
  fredokaone: "Fredoka",
  fredoka: "Fredoka",
  bangers: "Bangers",
  arcade: "Press Start 2P",
  pressstart2p: "Press Start 2P",
  merriweather: "Merriweather",
  oswald: "Oswald",
  luckiestguy: "Luckiest Guy",
  sourcesanspro: "Source Sans 3",
  sourcesans: "Source Sans 3",
  robotomono: "Roboto Mono",
  code: "Roboto Mono",
  arial: "Liberation Sans",
  arialbold: "Liberation Sans",
  legacysourceSans: "Source Sans 3",
  sourceSans: "Source Sans 3",
};

const TEXT_CLASSES = new Set(["TextLabel", "TextButton", "TextBox"]);
const IMAGE_CLASSES = new Set(["ImageLabel", "ImageButton"]);
const FRAME_BG_CLASSES = new Set([
  "Frame",
  "ScrollingFrame",
  "CanvasGroup",
  "VideoFrame",
  "ViewportFrame",
]);
const GUI_CLASSES = new Set([
  ...TEXT_CLASSES,
  ...IMAGE_CLASSES,
  ...FRAME_BG_CLASSES,
  "ScreenGui",
]);

const DECORATORS = new Set([
  "UICorner",
  "UIStroke",
  "UIGradient",
  "UIPadding",
  "UIListLayout",
  "UIGridLayout",
  "UITableLayout",
  "UIFlexItem",
  "UIAspectRatioConstraint",
  "UISizeConstraint",
  "UITextSizeConstraint",
  "UIScale",
  "UIScrollBar",
  "UIShadow",
  "UIViewport",
]);

export function isDecorator(node) {
  if (!node) return false;
  const cls = node.ClassName || "";
  if (DECORATORS.has(cls)) return true;
  // Any other UI* class (future decorators/constraints) is not a drawn GuiObject.
  return /^UI[A-Z]/.test(cls) && !/^UIImage/.test(cls);
}

function esc(s) {
  return String(s ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function clamp(n, lo, hi) {
  return Math.min(hi, Math.max(lo, n));
}

function num(v, fallback) {
  return typeof v === "number" && Number.isFinite(v) ? v : fallback;
}

function rgbArray(c, fallback = [255, 255, 255]) {
  if (Array.isArray(c) && c.length >= 3) {
    return [clamp(num(c[0], fallback[0]), 0, 255), clamp(num(c[1], fallback[1]), 0, 255), clamp(num(c[2], fallback[2]), 0, 255)];
  }
  return fallback;
}

function rgba(c, alpha = 1, fallback) {
  const [r, g, b] = rgbArray(c, fallback);
  return `rgba(${Math.round(r)}, ${Math.round(g)}, ${Math.round(b)}, ${clamp(alpha, 0, 1)})`;
}

function color3(c, fallback) {
  const [r, g, b] = rgbArray(c, fallback);
  return `rgb(${Math.round(r)}, ${Math.round(g)}, ${Math.round(b)})`;
}

export function fontFamily(family) {
  if (!family || typeof family !== "string") return "Source Sans 3";
  let base = family.split("/").pop() || family;
  base = base.replace(/\.json$/i, "").replace(/[^a-zA-Z0-9]/g, "").toLowerCase();
  if (FONT_MAP[base]) return FONT_MAP[base];
  // Family may already be a CSS-ish font name like "Montserrat".
  if (/^[A-Za-z ]+$/.test(family)) return family;
  return "Source Sans 3";
}

function fontInfo(props) {
  const ff = props.FontFace;
  if (ff && typeof ff === "object") {
    return {
      family: fontFamily(ff.Family),
      weight: clamp(num(ff.Weight, 400), 100, 900),
      style: String(ff.Style || "Normal").toLowerCase() === "italic" ? "italic" : "normal",
    };
  }
  if (props.Font) {
    const name = String(props.Font);
    let weight = 400;
    let family = name;
    if (/Bold/i.test(name)) weight = 700;
    if (/SemiBold/i.test(name)) weight = 600;
    family = name.replace(/Bold|SemiBold|Italic/gi, "") || name;
    return { family: fontFamily(family), weight, style: /Italic/i.test(name) ? "italic" : "normal" };
  }
  return { family: "Source Sans 3", weight: 400, style: "normal" };
}

function attr(tag, name) {
  const re = new RegExp(`${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`, "i");
  const m = tag.match(re);
  return m ? (m[1] ?? m[2]) : null;
}

// Convert Roblox rich text to a safe subset of HTML.
export function renderRichText(text) {
  const src = String(text ?? "");
  const re = /<\/?([a-zA-Z]+)([^>]*)>/g;
  const out = [];
  let last = 0;
  let m;
  while ((m = re.exec(src))) {
    out.push(esc(src.slice(last, m.index)));
    last = m.index + m[0].length;
    const raw = m[0];
    const closing = raw.startsWith("</");
    const tag = m[1].toLowerCase();
    if (tag === "br") {
      out.push("<br>");
    } else if (["b", "i", "u", "s"].includes(tag)) {
      out.push(`<${closing ? "/" : ""}${tag}>`);
    } else if (tag === "font") {
      if (closing) {
        out.push("</span>");
      } else {
        const styles = [];
        const col = attr(raw, "color");
        if (col) {
          if (/^#[0-9a-fA-F]{3,8}$/.test(col.trim())) {
            styles.push(`color:${col.trim()}`);
          } else if (/^rgba?\([\d\s.,%]+\)$/i.test(col.trim())) {
            styles.push(`color:${col.trim()}`);
          }
        }
        const size = attr(raw, "size");
        if (size && /^\d+(\.\d+)?$/.test(size.trim())) {
          styles.push(`font-size:${Number(size.trim())}px`);
        }
        out.push(`<span${styles.length ? ` style="${styles.join(";")}"` : ""}>`);
      }
    } else {
      // Unsupported tag: show it literally, like Roblox would.
      out.push(esc(raw));
    }
  }
  out.push(esc(src.slice(last)));
  return out.join("");
}

function lerp(a, b, t) {
  return a + (b - a) * t;
}

function sampleStops(stops, t) {
  if (!stops.length) return null;
  if (t <= stops[0][0]) return stops[0][1];
  if (t >= stops[stops.length - 1][0]) return stops[stops.length - 1][1];
  for (let i = 0; i < stops.length - 1; i++) {
    const [t0, v0] = stops[i];
    const [t1, v1] = stops[i + 1];
    if (t >= t0 && t <= t1) {
      const k = t1 === t0 ? 0 : (t - t0) / (t1 - t0);
      if (Array.isArray(v0)) return v0.map((c, j) => lerp(c, v1[j], k));
      return lerp(v0, v1, k);
    }
  }
  return stops[stops.length - 1][1];
}

// Roblox multiplies UIGradient.Color into BackgroundColor3, and BackgroundTransparency
// still applies on top of UIGradient.Transparency.
export function gradientCss(grad, baseColor, backgroundTransparency = 0) {
  const p = grad.props || {};
  const colorStops = (Array.isArray(p.Color) ? p.Color : [])
    .filter((s) => Array.isArray(s) && s.length >= 2)
    .map(([t, c]) => [clamp(num(t, 0), 0, 1), rgbArray(c, baseColor)])
    .sort((a, b) => a[0] - b[0]);
  const transStops = (Array.isArray(p.Transparency) ? p.Transparency : [])
    .filter((s) => Array.isArray(s) && s.length >= 2)
    .map(([t, v]) => [clamp(num(t, 0), 0, 1), clamp(num(v, 0), 0, 1)])
    .sort((a, b) => a[0] - b[0]);
  const colors = colorStops.length ? colorStops : [[0, rgbArray(baseColor)], [1, rgbArray(baseColor)]];
  const ts = new Set([0, 1]);
  for (const [t] of colors) ts.add(t);
  for (const [t] of transStops) ts.add(t);
  const sorted = [...ts].sort((a, b) => a - b);
  const parts = sorted.map((t) => {
    const g = sampleStops(colors, t);
    const base = rgbArray(baseColor);
    const c = colorStops.length ? [0, 1, 2].map((i) => (g[i] * base[i]) / 255) : g;
    const tr = transStops.length ? sampleStops(transStops, t) : 0;
    const alpha = clamp((1 - tr) * (1 - backgroundTransparency), 0, 1);
    return `rgba(${Math.round(c[0])}, ${Math.round(c[1])}, ${Math.round(c[2])}, ${alpha}) ${(t * 100).toFixed(2)}%`;
  });
  const rotation = num(p.Rotation, 0);
  // Roblox: 0deg = left->right, positive is counter-clockwise. CSS: 90deg = left->right.
  const cssDeg = 90 - rotation;
  return `linear-gradient(${cssDeg}deg, ${parts.join(", ")})`;
}

function findDecorators(node) {
  const out = {};
  for (const child of Array.isArray(node.children) ? node.children : []) {
    if (isDecorator(child)) {
      const key = child.ClassName;
      if (!out[key]) out[key] = child;
      if (!out._all) out._all = [];
      out._all.push(child);
    }
  }
  return out;
}

function styleDecl(styles) {
  return Object.entries(styles)
    .filter(([, v]) => v !== undefined && v !== null && v !== "")
    .map(([k, v]) => `${k}:${v}`)
    .join(";");
}

function imageLabel(src) {
  const s = String(src ?? "");
  if (!s) return "(no image)";
  // Keep asset ids readable; truncate long URLs.
  const short = s.length > 34 ? s.slice(0, 31) + "..." : s;
  return short;
}

function renderGuiNode(node, parentPos, opts) {
  const props = node.props && typeof node.props === "object" ? node.props : {};
  const cls = node.ClassName || "Frame";
  const pos = Array.isArray(node.AbsolutePosition) ? node.AbsolutePosition : [0, 0];
  const size = Array.isArray(node.AbsoluteSize) ? node.AbsoluteSize : [0, 0];
  const px = num(pos[0], 0);
  const py = num(pos[1], 0);
  const w = Math.max(0, num(size[0], 0));
  const h = Math.max(0, num(size[1], 0));
  const dec = findDecorators(node);
  const styles = {
    position: "absolute",
    left: `${px - parentPos[0]}px`,
    top: `${py - parentPos[1]}px`,
    width: `${w}px`,
    height: `${h}px`,
    "box-sizing": "border-box",
    "z-index": String(num(props.ZIndex, 1)),
  };

  const isScreen = cls === "ScreenGui" || cls === "LayerCollector";
  const isFrameLike = FRAME_BG_CLASSES.has(cls);
  const isText = TEXT_CLASSES.has(cls);
  const isImage = IMAGE_CLASSES.has(cls);

  const hasBgProp = props.BackgroundColor3 !== undefined || props.BackgroundTransparency !== undefined;
  let bgColor = rgbArray(props.BackgroundColor3, [163, 162, 165]);
  let bgTransparency;
  if (props.BackgroundTransparency !== undefined) {
    bgTransparency = clamp(num(props.BackgroundTransparency, 0), 0, 1);
  } else if (hasBgProp || isFrameLike) {
    bgTransparency = 0;
  } else {
    bgTransparency = 1;
  }

  let bgImage = null;
  if (dec.UIGradient) {
    bgImage = gradientCss(dec.UIGradient, bgColor, bgTransparency ?? 0);
  }

  if (!isScreen) {
    if (bgImage && bgTransparency < 1) {
      styles["background-image"] = bgImage;
      // The gradient already carries the base colour and both transparencies.
      styles["background-color"] = "transparent";
    } else if (bgTransparency < 1) {
      styles["background-color"] = rgba(bgColor, 1 - bgTransparency);
    }

    if (props.ClipsDescendants === true || cls === "ScrollingFrame" || cls === "CanvasGroup") {
      styles.overflow = "hidden";
    }

    const corner = dec.UICorner;
    if (corner) {
      const cr = (corner.props && corner.props.CornerRadius) || [0, 0];
      const scale = num(cr[0], 0);
      const offset = num(cr[1], 0);
      const radius = Math.max(0, scale * Math.min(w, h) + offset);
      if (radius > 0) styles["border-radius"] = `${radius}px`;
    }

    // Borders: BorderSizePixel and UIStroke become inset shadows so they don't affect layout.
    const shadows = [];
    const borderSize = num(props.BorderSizePixel, 0);
    if (borderSize > 0) {
      const bc = rgba(props.BorderColor3, 1, [27, 42, 53]);
      shadows.push(`inset 0 0 0 ${borderSize}px ${bc}`);
    }
    if (dec.UIStroke) {
      const sp = dec.UIStroke.props || {};
      const t = Math.max(0, num(sp.Thickness, 1));
      const tr = clamp(num(sp.Transparency, 0), 0, 1);
      if (t > 0 && tr < 1) {
        const mode = String(sp.ApplyStrokeMode || "Border");
        if (mode !== "Contextual" || !isText) {
          shadows.push(`inset 0 0 0 ${t}px ${rgba(sp.Color, 1 - tr, [0, 0, 0])}`);
        } else {
          const strokeColor = rgba(sp.Color, 1 - tr, [0, 0, 0]);
          styles["-webkit-text-stroke"] = `${Math.min(t, 4)}px ${strokeColor}`;
          styles["paint-order"] = "stroke fill";
        }
      }
    }
    if (shadows.length) styles["box-shadow"] = shadows.join(", ");

    const rotation = num(props.Rotation, 0);
    if (rotation) styles.transform = `rotate(${-rotation}deg)`;

    if (cls === "CanvasGroup") {
      const gt = clamp(num(props.GroupTransparency, 0), 0, 1);
      if (gt > 0) styles.opacity = String(1 - gt);
    }
  }

  const attrs = [
    `class="gui gui-${esc(cls)}"`,
    `data-class="${esc(cls)}"`,
    `data-name="${esc(node.Name ?? "")}"`,
  ].join(" ");

  const inner = [];
  const pad = dec.UIPadding ? dec.UIPadding.props || {} : null;

  if (isText) {
    // Background gradient on a text object with transparent background paints the text itself.
    let textGradient = null;
    if (bgImage && !isScreen && bgTransparency >= 0.999) {
      textGradient = bgImage;
    }
    if (pad && (pad.PaddingLeft || pad.PaddingRight || pad.PaddingTop || pad.PaddingBottom)) {
      const p = (v) => {
        if (Array.isArray(v)) return `${num(v[1], 0)}px`;
        return `${num(v, 0)}px`;
      };
      styles.padding = `${p(pad.PaddingTop)} ${p(pad.PaddingRight)} ${p(pad.PaddingBottom)} ${p(pad.PaddingLeft)}`;
    }

    const fi = fontInfo(props);
    const textSize = Math.max(1, num(props.TextSize, 14));
    const textColor = rgbArray(props.TextColor3, [0, 0, 0]);
    const xAlign = String(props.TextXAlignment || "Left");
    const yAlign = String(props.TextYAlignment || "Top");
    const justify = xAlign === "Center" ? "center" : xAlign === "Right" ? "flex-end" : "flex-start";
    const align = yAlign === "Center" ? "center" : yAlign === "Bottom" ? "flex-end" : "flex-start";
    const rawText = props.Text !== undefined && props.Text !== null ? String(props.Text) : "";
    let content;
    if (props.RichText === true) {
      content = renderRichText(rawText);
    } else {
      content = esc(rawText);
    }
    if (!rawText && props.PlaceholderText) {
      content = esc(String(props.PlaceholderText));
      styles.opacity = "0.55";
    }
    if (textGradient) {
      // Clip background gradient to the text glyphs.
      styles["background-image"] = textGradient;
      styles["background-color"] = "transparent";
      styles["-webkit-background-clip"] = "text";
      styles["background-clip"] = "text";
      styles.color = "transparent";
    }
    const textStyles = {
      "font-family": `'${fi.family}', 'DejaVu Sans', sans-serif`,
      "font-weight": String(fi.weight),
      "font-style": fi.style,
      "font-size": `${textSize}px`,
      "line-height": "1.15",
      color: textGradient ? undefined : color3(textColor),
      "text-align": xAlign.toLowerCase() === "center" ? "center" : xAlign.toLowerCase() === "right" ? "right" : "left",
      "white-space": props.TextWrapped === true ? "pre-wrap" : "pre",
      "overflow-wrap": props.TextWrapped === true ? "break-word" : "normal",
      display: "flex",
      "flex-direction": "column",
      "justify-content": align,
      "align-items": justify === "flex-start" ? "stretch" : justify,
      width: "100%",
      height: "100%",
      overflow: "hidden",
    };
    if (justify !== "flex-start") {
      textStyles["text-align"] = justify === "center" ? "center" : "right";
    }
    // Wrapped text with horizontal alignment needs text node width 100%; use inner block for alignment.
    inner.push(
      `<div class="gui-text" style="${styleDecl(textStyles)}"><div style="${
        justify === "flex-start" ? "" : "width:100%;"
      }white-space:inherit;overflow-wrap:inherit;text-align:inherit;">${content}</div></div>`
    );
  }

  if (isImage) {
    const img = props.Image ? String(props.Image) : "";
    const tint = rgbArray(props.ImageColor3, [255, 255, 255]);
    const tr = clamp(num(props.ImageTransparency, 0), 0, 1);
    const isUntinted = tint.every((c) => c >= 254);
    const label = imageLabel(img);
    const checker = `repeating-conic-gradient(#3b3f48 0% 25%, #2a2d34 0% 50%)`;
    const phStyle = styleDecl({
      position: "absolute",
      inset: "0",
      "background-image": isUntinted ? checker : `${checker}`,
      "background-color": isUntinted ? undefined : color3(tint),
      "background-size": "20px 20px",
      "background-blend-mode": isUntinted ? undefined : "multiply",
      display: "flex",
      "align-items": "center",
      "justify-content": "center",
      opacity: tr > 0 ? String(1 - tr) : undefined,
    });
    const badgeStyle = styleDecl({
      "font-family": "'Roboto Mono', monospace",
      "font-size": "10px",
      "line-height": "1.2",
      color: "rgba(255,255,255,0.82)",
      background: "rgba(0,0,0,0.5)",
      padding: "2px 5px",
      "border-radius": "4px",
      "max-width": "88%",
      overflow: "hidden",
      "text-overflow": "ellipsis",
      "white-space": "nowrap",
    });
    inner.push(
      `<div class="gui-image-placeholder" style="${phStyle}"><span style="${badgeStyle}">${esc(label)}</span></div>`
    );
    if (dec.UIGradient && bgTransparency < 1) {
      inner.push(`<div style="position:absolute;inset:0;background-image:${bgImage};pointer-events:none;"></div>`);
    }
  }

  // Drawable children (skip decorators; they were folded into this node).
  for (const child of Array.isArray(node.children) ? node.children : []) {
    if (!child || isDecorator(child)) continue;
    inner.push(renderGuiNode(child, [px, py], opts));
  }

  return `<div ${attrs} style="${styleDecl(styles)}">${inner.join("")}</div>`;
}

export function fontFaceCss() {
  const cssPath = path.join(PREVIEW_DIR, "fonts.css");
  const css = fs.readFileSync(cssPath, "utf8");
  return css.replace(/url\('fonts\/([^']+)'\)/g, (_, file) => {
    return `url('${pathToFileURL(path.join(FONTS_DIR, file)).href}')`;
  });
}

export function snapshotToHtml(snapshot, opts = {}) {
  const viewport = Array.isArray(snapshot && snapshot.viewport) ? snapshot.viewport : [800, 600];
  const vw = Math.max(1, Math.round(num(viewport[0], 800)));
  const vh = Math.max(1, Math.round(num(viewport[1], 600)));
  const root = snapshot && snapshot.root;
  if (!root) throw new Error("snapshot.root is required");
  const rootPos = Array.isArray(root.AbsolutePosition) ? root.AbsolutePosition : [0, 0];
  const body = renderGuiNode(root, [num(rootPos[0], 0), num(rootPos[1], 0)], opts);

  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=${vw}, initial-scale=1">
<title>${esc((root.Name || "Roblox GUI") + " preview")}</title>
<style>
${fontFaceCss()}
html, body { margin: 0; padding: 0; width: ${vw}px; height: ${vh}px; overflow: hidden; }
body { background: ${opts.background || "#24262b"}; position: relative; }
.gui { position: absolute; box-sizing: border-box; }
.gui-text > div { box-sizing: border-box; }
.gui-ScreenGui { pointer-events: none; }
</style>
</head>
<body>
${body}
</body>
</html>
`;
}
