// Paints models dumped by scripts/ui/models.luau (stage 8m) with three.js in Chromium: the
// items stand in a row on a grass plate, seen from the RTS camera's angle.
//
//   node scripts/ui/render3d.js <models.json> <out.png> [threeDir] [--top]
//
// threeDir holds node_modules/three (any folder where `npm i three` ran).

const fs = require("fs");
const path = require("path");
const { chromium } = require("playwright");

const [dumpPath, outPath, threeArg, flag] = process.argv.slice(2);
const threeDir = threeArg || process.env.THREE_DIR || "";
const three = fs.readFileSync(path.join(threeDir, "node_modules/three/build/three.min.js"), "utf8");
const dump = fs.readFileSync(dumpPath, "utf8");

const page = `<!doctype html><html><body style="margin:0;background:#9cc3e6">
<script>${three}</script>
<script>
const dump = ${dump};
const CAM = dump.camera; // stage 8n: a scene seen through its own camera
const W = CAM ? Math.round(560 * CAM.aspect) : 1600, H = CAM ? 560 : 900;
const renderer = new THREE.WebGLRenderer({ antialias: true, preserveDrawingBuffer: true });
renderer.setSize(W, H);
renderer.shadowMap.enabled = true;
document.body.appendChild(renderer.domElement);
const scene = new THREE.Scene();
scene.background = new THREE.Color(0x9cc3e6);
scene.add(new THREE.HemisphereLight(0xffffff, 0x556644, 1.1));
const sun = new THREE.DirectionalLight(0xffffff, 1.6);
sun.position.set(-60, 140, -90);
sun.castShadow = true;
sun.shadow.mapSize.set(4096, 4096);
const sc = sun.shadow.camera; sc.left = -300; sc.right = 300; sc.top = 300; sc.bottom = -300; sc.far = 900;
scene.add(sun);
function wedge() {
  // Roblox wedge: tall at +Z, sloping down towards -Z
  const g = new THREE.BufferGeometry();
  const v = [
    -0.5,-0.5,-0.5, 0.5,-0.5,-0.5, 0.5,-0.5,0.5, -0.5,-0.5,0.5, // bottom 0..3
    -0.5,0.5,0.5, 0.5,0.5,0.5, // top edge at +Z 4,5
  ];
  const idx = [0,2,1, 0,3,2, 3,4,5, 3,5,2, 0,1,5, 0,5,4, 0,4,3, 1,2,5];
  g.setAttribute("position", new THREE.Float32BufferAttribute(v, 3));
  g.setIndex(idx); g.computeVertexNormals();
  return g;
}
const geos = {
  Block: new THREE.BoxGeometry(1, 1, 1),
  Ball: new THREE.SphereGeometry(0.5, 24, 16),
  Cylinder: new THREE.CylinderGeometry(0.5, 0.5, 1, 24).rotateZ(Math.PI / 2),
  Wedge: wedge(),
};
// lay the items out in a grid (COLS per row), each centred on its own cell
const COLS = ${Number(process.env.COLS || 6)};
const sizes = [];
const groups = dump.items.map((item) => {
  const g = new THREE.Group();
  for (const p of item.parts) {
    const geo = p.class === "WedgePart" ? geos.Wedge : (geos[p.shape] || geos.Block);
    const neon = p.material === "Neon";
    const mat = new THREE.MeshStandardMaterial({
      color: new THREE.Color(p.color[0], p.color[1], p.color[2]),
      emissive: neon ? new THREE.Color(p.color[0], p.color[1], p.color[2]) : 0x000000,
      emissiveIntensity: neon ? 1.2 : 0,
      metalness: ["Metal", "DiamondPlate", "Foil", "CorrodedMetal"].includes(p.material) ? 0.45 : 0.0,
      roughness: p.material === "Glass" ? 0.1 : 0.75,
      transparent: p.transparency > 0 || p.material === "Glass",
      opacity: p.material === "Glass" ? Math.min(1 - p.transparency, 0.7) : 1 - p.transparency,
    });
    const m = new THREE.Mesh(geo, mat);
    const c = p.cf;
    const mtx = new THREE.Matrix4().set(c[3], c[4], c[5], c[0], c[6], c[7], c[8], c[1], c[9], c[10], c[11], c[2], 0, 0, 0, 1);
    m.applyMatrix4(new THREE.Matrix4().makeScale(p.size[0], p.size[1], p.size[2]));
    m.applyMatrix4(mtx);
    m.castShadow = true; m.receiveShadow = true;
    g.add(m);
  }
  const box = new THREE.Box3().setFromObject(g);
  sizes.push(box);
  return g;
});
let cell = 6, tall = 4;
for (const b of sizes) { cell = Math.max(cell, b.max.x - b.min.x, b.max.z - b.min.z); tall = Math.max(tall, b.max.y); }
cell += 3;
const rows = Math.ceil(groups.length / COLS), cols = Math.min(COLS, groups.length);
if (CAM) {
  groups.forEach((g) => scene.add(g));
  const sky = document.createElement("canvas"); sky.width = 2; sky.height = 256;
  const ctx = sky.getContext("2d"); const grad = ctx.createLinearGradient(0, 0, 0, 256);
  const c = (v) => "rgb(" + v.map((x) => Math.round(x * 255)).join(",") + ")";
  grad.addColorStop(0, c(CAM.sky[0])); grad.addColorStop(1, c(CAM.sky[1]));
  ctx.fillStyle = grad; ctx.fillRect(0, 0, 2, 256);
  scene.background = new THREE.CanvasTexture(sky);
  const cam = new THREE.PerspectiveCamera(CAM.fov, W / H, 0.5, 6000);
  cam.position.set(...CAM.eye);
  cam.lookAt(CAM.eye[0] + CAM.look[0], CAM.eye[1] + CAM.look[1], CAM.eye[2] + CAM.look[2]);
  renderer.render(scene, cam);
  window.done = true;
  throw new Error("__done");
}
groups.forEach((g, i) => {
  const r = Math.floor(i / COLS), q = i % COLS;
  g.position.x = (q - (cols - 1) / 2) * cell;
  g.position.z = (r - (rows - 1) / 2) * cell * 1.1;
  scene.add(g);
});
const ground = new THREE.Mesh(new THREE.PlaneGeometry(4000, 4000), new THREE.MeshStandardMaterial({ color: 0x6f9a4a }));
ground.rotation.x = -Math.PI / 2; ground.position.y = -0.05; ground.receiveShadow = true;
scene.add(ground);
const fromTop = ${JSON.stringify(flag === "--top")};
const spanX = cols * cell, spanZ = rows * cell * 1.1;
const cam = new THREE.PerspectiveCamera(28, W / H, 0.5, 6000);
const dist = Math.max(spanX / (2 * Math.tan(14 * Math.PI / 180) * (W / H)), (spanZ * 0.62 + tall) / (2 * Math.tan(14 * Math.PI / 180))) * 1.15;
// the fronts face -Z: look at them from -Z, from above like the RTS camera
const elev = fromTop ? 1.25 : 0.62;
cam.position.set(0, Math.sin(elev) * dist + tall * 0.4, -Math.cos(elev) * dist);
cam.lookAt(0, tall * 0.35, 0);
renderer.render(scene, cam);
window.done = true;
</script></body></html>`;

(async () => {
  const browser = await chromium.launch({ args: ["--use-gl=swiftshader", "--enable-webgl", "--ignore-gpu-blocklist"] });
  const cam = JSON.parse(dump).camera;
  const tab = await browser.newPage({ viewport: cam ? { width: Math.round(560 * cam.aspect), height: 560 } : { width: 1600, height: 900 } });
  tab.on("pageerror", (e) => { if (e.message !== "__done") console.error("page error:", e.message); });
  await tab.setContent(page);
  await tab.waitForFunction("window.done === true", null, { timeout: 60000 });
  await tab.screenshot({ path: outPath });
  await browser.close();
  console.log("-> " + outPath);
})();
