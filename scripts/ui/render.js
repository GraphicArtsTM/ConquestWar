// Paints a screen dumped by scripts/ui/preview.luau (stage 8k) with Chromium: 9-slice kit
// pieces, tints, rounded corners, outlines, gradients and scaled text the way Roblox shows
// them, so the interface can be checked against the concept screens without the game.
//
//   node scripts/ui/render.js <dump.json> <out.png> [fontsDir]
//
// fontsDir holds node_modules/@fontsource (montserrat, merriweather, nunito, fredoka):
// open stand-ins for Gotham, Merriweather, Builder Sans and Fredoka One.

const fs = require("fs");
const path = require("path");
const { chromium } = require("playwright");

const [dumpPath, outPath, fontsArg] = process.argv.slice(2);
const root = path.resolve(__dirname, "..", "..");
const dump = JSON.parse(fs.readFileSync(dumpPath, "utf8"));
if (!Array.isArray(dump.nodes)) dump.nodes = []; // an empty Lua table encodes as {}
const fontsDir = fontsArg || process.env.UI_FONTS || "";

function fontFaces() {
  const out = [];
  const add = (family, pkg, weights, subsets) => {
    for (const w of weights) {
      for (const sub of subsets) {
        const file = path.join(fontsDir, "node_modules/@fontsource", pkg, "files", `${pkg}-${sub}-${w}-normal.woff2`);
        if (fs.existsSync(file)) {
          const data = fs.readFileSync(file).toString("base64");
          out.push(`@font-face{font-family:'${family}';font-weight:${w};src:url(data:font/woff2;base64,${data}) format('woff2');}`);
        }
      }
    }
  };
  add("GothamSSm", "montserrat", [400, 500, 600, 700, 800, 900], ["latin", "cyrillic"]);
  add("Montserrat", "montserrat", [400, 500, 600, 700, 800, 900], ["latin", "cyrillic"]);
  add("Merriweather", "merriweather", [400, 700, 900], ["latin", "cyrillic"]);
  add("BuilderSans", "nunito", [400, 500, 600, 700, 800, 900], ["latin", "cyrillic"]);
  add("FredokaOne", "fredoka", [400, 500, 600, 700], ["latin"]);
  return out.join("\n");
}

const images = {};
for (const node of dump.nodes) {
  if (node.image && !node.image.file.startsWith("missing") && node.image.file !== "thumb") {
    const file = path.join(root, node.image.file);
    if (!images[node.image.file] && fs.existsSync(file)) {
      const mime = file.endsWith(".jpg") ? "image/jpeg" : "image/png";
      images[node.image.file] = `data:${mime};base64,` + fs.readFileSync(file).toString("base64");
    }
  }
}

const html = `<!doctype html><html><head><meta charset="utf-8"><style>
${fontFaces()}
html,body{margin:0;padding:0;background:#000;}
#stage{position:relative;width:${dump.width}px;height:${dump.height}px;overflow:hidden;background:#1d2430;}
.n{position:absolute;box-sizing:border-box;}
.t{position:absolute;display:flex;box-sizing:border-box;white-space:pre;font-family:GothamSSm,'Noto Color Emoji',sans-serif;}
.t span{display:block;}
canvas{position:absolute;left:0;top:0;}
</style></head><body><div id="stage"></div>
<script>
const dump = ${JSON.stringify(dump)};
const sources = ${JSON.stringify(images)};
</script></body></html>`;

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: dump.width, height: dump.height }, deviceScaleFactor: 1 });
  await page.setContent(html);
  await page.evaluate(async () => {
    await document.fonts.ready;
    const loaded = {};
    await Promise.all(
      Object.entries(sources).map(
        ([key, src]) =>
          new Promise((resolve) => {
            const img = new Image();
            img.onload = () => {
              loaded[key] = img;
              resolve();
            };
            img.onerror = resolve;
            img.src = src;
          })
      )
    );
    const stage = document.getElementById("stage");
    const rgba = (c, extra = 1) => `rgba(${c[0]},${c[1]},${c[2]},${(c[3] * extra).toFixed(3)})`;
    const FAMILY = {
      GothamSSm: "GothamSSm",
      Montserrat: "Montserrat",
      Merriweather: "Merriweather",
      BuilderSans: "BuilderSans",
      FredokaOne: "FredokaOne",
    };

    function gradientCss(g, base) {
      // a UIGradient multiplies the element's colours and alpha
      const stops = [];
      const times = new Set(g.colors.map((k) => k[0]).concat(g.transparency.map((k) => k[0])));
      const sorted = [...times].sort((a, b) => a - b);
      const sample = (keys, t, isColor) => {
        for (let i = 0; i < keys.length - 1; i++) {
          const [t0, v0] = keys[i];
          const [t1, v1] = keys[i + 1];
          if (t >= t0 && t <= t1) {
            const f = t1 > t0 ? (t - t0) / (t1 - t0) : 0;
            if (isColor) return [0, 1, 2].map((j) => v0[j] + (v1[j] - v0[j]) * f);
            return v0 + (v1 - v0) * f;
          }
        }
        return keys[keys.length - 1][1];
      };
      for (const t of sorted) {
        const c = sample(g.colors, t, true);
        const tr = sample(g.transparency, t, false);
        const col = [Math.round((c[0] * base[0]) / 255), Math.round((c[1] * base[1]) / 255), Math.round((c[2] * base[2]) / 255)];
        const shift = g.offset ? g.offset[0] : 0;
        stops.push(`rgba(${col[0]},${col[1]},${col[2]},${(base[3] * (1 - tr)).toFixed(3)}) ${((t + shift) * 100).toFixed(1)}%`);
      }
      return `linear-gradient(${g.rotation + 90}deg, ${stops.join(",")})`;
    }

    function drawImage(canvas, node) {
      const im = node.image;
      const ctx = canvas.getContext("2d");
      const w = canvas.width,
        h = canvas.height;
      if (im.file === "thumb") {
        ctx.fillStyle = "#d8c7a6";
        ctx.beginPath();
        ctx.arc(w / 2, h / 2, Math.min(w, h) * 0.42, 0, Math.PI * 2);
        ctx.fill();
        ctx.fillStyle = "#3a2a1a";
        ctx.beginPath();
        ctx.arc(w * 0.4, h * 0.45, Math.min(w, h) * 0.05, 0, Math.PI * 2);
        ctx.arc(w * 0.6, h * 0.45, Math.min(w, h) * 0.05, 0, Math.PI * 2);
        ctx.fill();
        return;
      }
      const img = loaded[im.file];
      if (!img) {
        ctx.fillStyle = "rgba(255,0,255,0.5)";
        ctx.fillRect(0, 0, w, h);
        ctx.fillStyle = "#fff";
        ctx.font = "10px sans-serif";
        ctx.fillText(im.file.slice(0, 30), 2, 12);
        return;
      }
      let [ox, oy] = im.offset;
      let [sw, sh] = im.size;
      if (sw <= 0 || sh <= 0) {
        sw = img.width;
        sh = img.height;
      }
      const off = document.createElement("canvas");
      off.width = w;
      off.height = h;
      const o = off.getContext("2d");
      o.imageSmoothingQuality = "high";
      if (im.scaleType === "Slice") {
        let [l, t, r, b] = im.slice;
        if (r <= l || b <= t) {
          l = 0; t = 0; r = sw; b = sh;
        }
        const s = im.sliceScale || 1;
        const srcX = [0, l, r, sw];
        const srcY = [0, t, b, sh];
        let dl = l * s,
          dr = (sw - r) * s,
          dt = t * s,
          db = (sh - b) * s;
        // corners shrink to fit a small box
        if (dl + dr > w) {
          const f = w / (dl + dr);
          dl *= f;
          dr *= f;
        }
        if (dt + db > h) {
          const f = h / (dt + db);
          dt *= f;
          db *= f;
        }
        const dstX = [0, dl, w - dr, w];
        const dstY = [0, dt, h - db, h];
        for (let i = 0; i < 3; i++)
          for (let j = 0; j < 3; j++) {
            const sx = srcX[i],
              sy = srcY[j],
              sww = srcX[i + 1] - srcX[i],
              shh = srcY[j + 1] - srcY[j];
            const dx = dstX[i],
              dy = dstY[j],
              dw = dstX[i + 1] - dstX[i],
              dh = dstY[j + 1] - dstY[j];
            if (sww > 0 && shh > 0 && dw > 0 && dh > 0) o.drawImage(img, ox + sx, oy + sy, sww, shh, dx, dy, dw, dh);
          }
      } else if (im.scaleType === "Fit" || im.scaleType === "Crop") {
        const fit = im.scaleType === "Fit" ? Math.min(w / sw, h / sh) : Math.max(w / sw, h / sh);
        const dw = sw * fit,
          dh = sh * fit;
        o.drawImage(img, ox, oy, sw, sh, (w - dw) / 2, (h - dh) / 2, dw, dh);
      } else if (im.scaleType === "Tile") {
        for (let x = 0; x < w; x += sw) for (let y = 0; y < h; y += sh) o.drawImage(img, ox, oy, sw, sh, x, y, sw, sh);
      } else {
        o.drawImage(img, ox, oy, sw, sh, 0, 0, w, h);
      }
      const [r, g, bb, a] = im.color;
      if (r < 255 || g < 255 || bb < 255) {
        o.globalCompositeOperation = "multiply";
        o.fillStyle = `rgb(${r},${g},${bb})`;
        o.fillRect(0, 0, w, h);
        o.globalCompositeOperation = "destination-in";
        if (im.scaleType === "Slice") {
          // re-mask with the alpha of the drawn picture
        }
      }
      ctx.globalAlpha = a;
      if (r < 255 || g < 255 || bb < 255) {
        // mask the tint by the alpha of a clean draw
        const mask = document.createElement("canvas");
        mask.width = w;
        mask.height = h;
        const m = mask.getContext("2d");
        m.drawImage(off, 0, 0);
        ctx.drawImage(off, 0, 0);
      } else {
        ctx.drawImage(off, 0, 0);
      }
      ctx.globalAlpha = 1;
    }

    function tintedDraw(canvas, node) {
      // tint: draw clean, multiply a colour over it, keep the clean alpha
      const im = node.image;
      const [r, g, b] = im.color;
      if (r >= 255 && g >= 255 && b >= 255) return drawImage(canvas, node);
      const clean = document.createElement("canvas");
      clean.width = canvas.width;
      clean.height = canvas.height;
      const plain = { ...node, image: { ...im, color: [255, 255, 255, 1] } };
      drawImage(clean, plain);
      const tint = document.createElement("canvas");
      tint.width = canvas.width;
      tint.height = canvas.height;
      const t = tint.getContext("2d");
      t.drawImage(clean, 0, 0);
      t.globalCompositeOperation = "multiply";
      t.fillStyle = `rgb(${r},${g},${b})`;
      t.fillRect(0, 0, tint.width, tint.height);
      t.globalCompositeOperation = "destination-in";
      t.drawImage(clean, 0, 0);
      const ctx = canvas.getContext("2d");
      ctx.globalAlpha = im.color[3];
      ctx.drawImage(tint, 0, 0);
      ctx.globalAlpha = 1;
    }

    function fitText(el, span, node) {
      const tx = node.text;
      const box = el.getBoundingClientRect();
      const w = node.w - tx.pad[0] - tx.pad[1];
      const h = node.h - tx.pad[2] - tx.pad[3];
      let lo = Math.max(1, tx.minSize),
        hi = Math.min(100, tx.maxSize);
      if (hi < lo) hi = lo;
      // Roblox: scaled text with TextWrapped off shrinks to stay on one line
      span.style.whiteSpace = tx.wrap ? "pre-wrap" : "pre";
      span.style.maxWidth = w + "px";
      const fits = (size) => {
        span.style.fontSize = size + "px";
        span.style.lineHeight = size * tx.lineHeight + "px";
        return span.scrollWidth <= w + 0.5 && span.scrollHeight <= h + 0.5 && span.offsetWidth <= w + 0.5;
      };
      let best = lo;
      for (let i = 0; i < 18; i++) {
        const mid = (lo + hi) / 2;
        if (fits(mid)) {
          best = mid;
          lo = mid;
        } else hi = mid;
      }
      fits(Math.floor(best));
    }

    function richToHtml(text) {
      return text
        .replace(/<br\s*\/?>/g, "\n")
        .replace(/<font([^>]*)>/g, (m, attrs) => {
          const color = /color="([^"]+)"/.exec(attrs);
          const size = /size="(\d+)"/.exec(attrs);
          let style = "";
          if (color) style += `color:${color[1].startsWith("rgb") ? color[1] : color[1]};`;
          if (size) style += `font-size:${size[1]}px;`;
          return `<span style="${style}display:inline">`;
        })
        .replace(/<\/font>/g, "</span>")
        .replace(/<\/?(stroke|uppercase|sc|smallcaps|mark)[^>]*>/g, "");
    }
    const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

    for (const node of dump.nodes) {
      if (node.w <= 0.5 || node.h <= 0.5) {
        if (!(node.text && node.w > 0)) continue;
      }
      const el = document.createElement("div");
      el.className = "n";
      el.style.left = node.x + "px";
      el.style.top = node.y + "px";
      el.style.width = Math.max(0, node.w) + "px";
      el.style.height = Math.max(0, node.h) + "px";
      el.dataset.path = node.path;
      if (node.rot) el.style.transform = `rotate(${node.rot}deg)`;
      if (node.corner) el.style.borderRadius = node.corner + "px";
      if (node.clip) {
        const [cx, cy, cw, ch] = node.clip;
        const top = cy - node.y,
          left = cx - node.x,
          right = node.x + node.w - (cx + cw),
          bottom = node.y + node.h - (cy + ch);
        el.style.clipPath = `inset(${top}px ${right}px ${bottom}px ${left}px)`;
      }
      if (node.bg) {
        el.style.background = node.gradient ? gradientCss(node.gradient, node.bg) : rgba(node.bg);
      }
      if (node.stroke) {
        el.style.boxShadow = `0 0 0 ${node.stroke.thickness}px ${rgba(node.stroke.color)}`;
      }
      if (node.image || node.viewport) {
        const canvas = document.createElement("canvas");
        canvas.width = Math.max(1, Math.round(node.w));
        canvas.height = Math.max(1, Math.round(node.h));
        canvas.style.width = node.w + "px";
        canvas.style.height = node.h + "px";
        if (node.corner) {
          el.style.overflow = "hidden";
        }
        if (node.viewport) {
          const ctx = canvas.getContext("2d");
          ctx.fillStyle = "rgba(90,120,160,0.35)";
          ctx.fillRect(0, 0, canvas.width, canvas.height);
          ctx.strokeStyle = "rgba(255,255,255,0.4)";
          ctx.strokeRect(1, 1, canvas.width - 2, canvas.height - 2);
          ctx.fillStyle = "rgba(255,255,255,0.7)";
          ctx.font = "12px sans-serif";
          ctx.fillText("3D", 4, 14);
        } else {
          tintedDraw(canvas, node);
        }
        el.appendChild(canvas);
      }
      stage.appendChild(el);
      if (node.text) {
        const tx = node.text;
        const t = document.createElement("div");
        t.className = "t";
        t.style.left = node.x + tx.pad[0] + "px";
        t.style.top = node.y + tx.pad[2] + "px";
        t.style.width = Math.max(0, node.w - tx.pad[0] - tx.pad[1]) + "px";
        t.style.height = Math.max(0, node.h - tx.pad[2] - tx.pad[3]) + "px";
        if (node.clip) t.style.clipPath = el.style.clipPath;
        if (node.rot) t.style.transform = `rotate(${node.rot}deg)`;
        t.style.justifyContent = tx.xa === "Left" ? "flex-start" : tx.xa === "Right" ? "flex-end" : "center";
        t.style.alignItems = tx.ya === "Top" ? "flex-start" : tx.ya === "Bottom" ? "flex-end" : "center";
        const span = document.createElement("span");
        span.style.textAlign = tx.xa === "Left" ? "left" : tx.xa === "Right" ? "right" : "center";
        span.style.color = rgba(tx.color);
        span.style.fontFamily = `${FAMILY[tx.font.family] || "Arial"}, 'Noto Color Emoji', sans-serif`;
        span.style.fontWeight = tx.font.weight;
        if (tx.font.italic) span.style.fontStyle = "italic";
        span.style.fontSize = tx.size + "px";
        span.style.lineHeight = tx.size * tx.lineHeight + "px";
        if (tx.wrap || tx.scaled) {
          span.style.whiteSpace = "pre-wrap";
          span.style.maxWidth = t.style.width;
          span.style.overflowWrap = "break-word";
        }
        if (tx.truncate) {
          span.style.overflow = "hidden";
          span.style.textOverflow = "ellipsis";
          span.style.maxWidth = t.style.width;
        }
        if (tx.rich) span.innerHTML = richToHtml(tx.text);
        else span.innerHTML = esc(tx.text);
        const st = node.textStroke || (tx.legacyStroke ? { color: tx.legacyStroke, thickness: 1 } : null);
        if (st && st.thickness > 0) {
          const k = st.thickness;
          const shadows = [];
          for (let a = 0; a < 16; a++) {
            const ang = (a / 16) * Math.PI * 2;
            shadows.push(`${(Math.cos(ang) * k).toFixed(2)}px ${(Math.sin(ang) * k).toFixed(2)}px 0 ${rgba(st.color)}`);
          }
          span.style.textShadow = shadows.join(",");
        }
        t.appendChild(span);
        stage.appendChild(t);
        if (tx.scaled) fitText(t, span, node);
        if (node.gradient && !node.bg) {
          // gradient on text: rough, tint by the first colour
        }
      }
    }
  });
  await page.screenshot({ path: outPath });
  await browser.close();
})();
