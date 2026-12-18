import test from "node:test";
import assert from "node:assert/strict";
import { snapshotToHtml, renderRichText, fontFamily, gradientCss } from "./lib/convert.mjs";

function snapshotWith(node) {
  return {
    viewport: [800, 600],
    root: {
      ClassName: "ScreenGui",
      Name: "TestScreen",
      AbsolutePosition: [0, 0],
      AbsoluteSize: [800, 600],
      props: {},
      children: [node],
    },
  };
}

function node(ClassName, props = {}, extra = {}) {
  return {
    ClassName,
    Name: `Test${ClassName}`,
    AbsolutePosition: [10, 20],
    AbsoluteSize: [200, 100],
    props,
    children: [],
    ...extra,
  };
}

test("Frame: background, corner, stroke, gradient, padding, layout ignored", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node(
        "Frame",
        {
          BackgroundColor3: [20, 40, 60],
          BackgroundTransparency: 0.1,
          ClipsDescendants: true,
          ZIndex: 4,
        },
        {
          children: [
            { ClassName: "UICorner", props: { CornerRadius: [0.25, 4] } },
            { ClassName: "UIStroke", props: { Color: [255, 0, 0], Thickness: 2, Transparency: 0.5 } },
            {
              ClassName: "UIGradient",
              props: { Color: [[0, [255, 0, 0]], [1, [0, 0, 255]]], Rotation: 90 },
            },
            { ClassName: "UIPadding", props: { PaddingLeft: [0, 8], PaddingTop: [0, 4] } },
            { ClassName: "UIListLayout", props: { Padding: [0, 8] } },
          ],
        }
      )
    )
  );
  assert.match(html, /class="gui gui-Frame"/);
  assert.match(html, /data-class="Frame"/);
  assert.match(html, /data-name="TestFrame"/);
  // Gradient colours multiply BackgroundColor3 (20, 40, 60); BackgroundTransparency 0.1 stays.
  assert.match(html, /background-image:linear-gradient\(0deg, rgba\(20, 0, 0, 0\.9\) 0\.00%, rgba\(0, 0, 60, 0\.9\) 100\.00%\)/);
  assert.match(html, /border-radius:29px/); // 0.25 * min(200,100) + 4
  assert.match(html, /box-shadow:inset 0 0 0 2px rgba\(255, 0, 0, 0\.5\)/);
  assert.match(html, /overflow:hidden/);
  assert.match(html, /z-index:4/);
  // Decorators must not emit their own drawn nodes.
  assert.doesNotMatch(html, /data-class="UICorner"/);
  assert.doesNotMatch(html, /data-class="UIListLayout"/);
});

test("TextLabel: text, color, alignment, wrapped, font mapping", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node("TextLabel", {
        Text: "Hello <world>",
        TextColor3: [10, 200, 30],
        TextSize: 24,
        TextXAlignment: "Center",
        TextYAlignment: "Bottom",
        TextWrapped: true,
        FontFace: { Family: "rbxasset://fonts/families/GothamSSm.json", Weight: 700, Style: "Italic" },
      })
    )
  );
  assert.match(html, /data-class="TextLabel"/);
  assert.match(html, /Hello &lt;world&gt;/);
  assert.match(html, /font-family:'Montserrat'/);
  assert.match(html, /font-weight:700/);
  assert.match(html, /font-style:italic/);
  assert.match(html, /font-size:24px/);
  assert.match(html, /color:rgb\(10, 200, 30\)/);
  assert.match(html, /text-align:center/);
  assert.match(html, /white-space:pre-wrap/);
  assert.match(html, /justify-content:flex-end/);
});

test("TextButton: renders as styled button with text", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node(
        "TextButton",
        {
          Text: "BUY",
          BackgroundColor3: [255, 196, 61],
          TextColor3: [20, 20, 20],
          TextSize: 16,
          TextXAlignment: "Center",
          TextYAlignment: "Center",
        },
        { children: [{ ClassName: "UICorner", props: { CornerRadius: [0, 12] } }] }
      )
    )
  );
  assert.match(html, /class="gui gui-TextButton"/);
  assert.match(html, /data-class="TextButton"/);
  assert.match(html, /background-color:rgba\(255, 196, 61, 1\)/);
  assert.match(html, /border-radius:12px/);
  assert.match(html, /BUY/);
});

test("TextBox: placeholder and text input frame", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node("TextBox", {
        PlaceholderText: "Enter name...",
        BackgroundColor3: [30, 30, 30],
        TextColor3: [255, 255, 255],
        TextSize: 14,
      })
    )
  );
  assert.match(html, /gui-TextBox/);
  assert.match(html, /data-class="TextBox"/);
  assert.match(html, /Enter name\.\.\./);
  assert.match(html, /background-color:rgba\(30, 30, 30, 1\)/);
});

test("ImageLabel: checkered placeholder, asset id and tint", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node("ImageLabel", {
        Image: "rbxassetid://123456789",
        ImageColor3: [255, 200, 100],
        BackgroundTransparency: 1,
      })
    )
  );
  assert.match(html, /data-class="ImageLabel"/);
  assert.match(html, /gui-image-placeholder/);
  assert.match(html, /rbxassetid:\/\/123456789/);
  assert.match(html, /repeating-conic-gradient/);
  assert.match(html, /background-blend-mode:multiply/);
});

test("ImageButton: clickable image placeholder", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node("ImageButton", { Image: "rbxassetid://987654321", ImageColor3: [255, 255, 255] })
    )
  );
  assert.match(html, /data-class="ImageButton"/);
  assert.match(html, /rbxassetid:\/\/987654321/);
  assert.match(html, /gui-image-placeholder/);
});

test("ScrollingFrame: clips and renders background", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node("ScrollingFrame", {
        BackgroundColor3: [12, 14, 30],
        ScrollBarThickness: 6,
      })
    )
  );
  assert.match(html, /data-class="ScrollingFrame"/);
  assert.match(html, /overflow:hidden/);
  assert.match(html, /background-color:rgba\(12, 14, 30, 1\)/);
});

test("CanvasGroup: clips and applies group transparency", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node(
        "CanvasGroup",
        {
          BackgroundColor3: [40, 40, 80],
          GroupTransparency: 0.5,
        },
        {
          children: [
            node("TextLabel", { Text: "Child", TextColor3: [255, 255, 255], TextSize: 12 }),
          ],
        }
      )
    )
  );
  assert.match(html, /data-class="CanvasGroup"/);
  assert.match(html, /opacity:0\.5/);
  assert.match(html, /overflow:hidden/);
  assert.match(html, /data-name="TestTextLabel"/);
  assert.match(html, /Child/);
});

test("RichText converts allowed tags and strips unknown ones", () => {
  const out = renderRichText(
    'A <b>bold</b> <i>it</i> <u>u</u> <s>s</s> <font color="#ffd166" size="22">gold</font><br/><script>x</script>'
  );
  assert.equal(
    out,
    'A <b>bold</b> <i>it</i> <u>u</u> <s>s</s> <span style="color:#ffd166;font-size:22px">gold</span><br>&lt;script&gt;x&lt;/script&gt;'
  );
});

test("Font families map to Google font equivalents", () => {
  assert.equal(fontFamily("rbxasset://fonts/families/GothamSSm.json"), "Montserrat");
  assert.equal(fontFamily("rbxasset://fonts/families/BuilderSans.json"), "Inter");
  assert.equal(fontFamily("rbxasset://fonts/families/FredokaOne.json"), "Fredoka");
  assert.equal(fontFamily("rbxasset://fonts/families/Bangers.json"), "Bangers");
  assert.equal(fontFamily("rbxasset://fonts/families/PressStart2P.json"), "Press Start 2P");
  assert.equal(fontFamily("rbxasset://fonts/families/Merriweather.json"), "Merriweather");
  assert.equal(fontFamily("rbxasset://fonts/families/Oswald.json"), "Oswald");
  assert.equal(fontFamily("rbxasset://fonts/families/LuckiestGuy.json"), "Luckiest Guy");
  assert.equal(fontFamily("rbxasset://fonts/families/SourceSansPro.json"), "Source Sans 3");
  assert.equal(fontFamily("rbxasset://fonts/families/RobotoMono.json"), "Roboto Mono");
});

test("UIGradient folds Transparency stops into alpha", () => {
  const css = gradientCss(
    {
      ClassName: "UIGradient",
      props: {
        Color: [[0, [255, 0, 0]], [1, [0, 0, 255]]],
        Transparency: [[0, 0], [1, 1]],
        Rotation: 0,
      },
    },
    [255, 255, 255]
  );
  assert.equal(
    css,
    "linear-gradient(90deg, rgba(255, 0, 0, 1) 0.00%, rgba(0, 0, 255, 0) 100.00%)"
  );
});

test("UIGradient multiplies the background colour and keeps BackgroundTransparency", () => {
  const css = gradientCss(
    {
      ClassName: "UIGradient",
      props: { Color: [[0, [255, 255, 255]], [1, [128, 128, 128]]], Rotation: 90 },
    },
    [200, 100, 50],
    0.8
  );
  assert.equal(
    css,
    "linear-gradient(0deg, rgba(200, 100, 50, 0.19999999999999996) 0.00%, rgba(100, 50, 25, 0.19999999999999996) 100.00%)"
  );
});

test("Nested children are positioned relative to their parent and clipped", () => {
  const html = snapshotToHtml(
    snapshotWith(
      node(
        "Frame",
        { ClipsDescendants: true },
        {
          children: [
            node("TextLabel", { Text: "Kid", TextColor3: [255, 255, 255], TextSize: 12 }, {
              AbsolutePosition: [30, 40],
              AbsoluteSize: [50, 20],
            }),
          ],
        }
      )
    )
  );
  // Parent at (10,20), child at (30,40) => relative left 20px, top 20px.
  assert.match(html, /data-name="TestTextLabel" style="position:absolute;left:20px;top:20px;width:50px;height:20px/);
});
