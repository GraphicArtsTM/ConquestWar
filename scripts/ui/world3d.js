// Paints a world dumped by scripts/ui/world.luau (stage 8y) with three.js in Chromium.
//
//   node scripts/ui/world3d.js <world.json> <out.png> <threeDir> [top | spot:<x>:<z>[:<dist>[:<yaw>]]]
//
// "top" shows the whole arena from above; "spot" looks at a point the way the RTS camera does
// (pitch 55 degrees, field of view 45, distance 50..250, yaw in degrees, 0 = looking north).
// Terrain voxels become columns (smooth terrain is drawn blocky, heights from occupancy); the
// parts are instanced by shape, so the ~20 000 pieces of a match draw at once.

const fs = require("fs");
const path = require("path");
const { chromium } = require("playwright");

const [dumpPath, outPath, threeDir, view] = process.argv.slice(2);
const three = fs.readFileSync(path.join(threeDir, "node_modules/three/build/three.min.js"), "utf8");
const dump = fs.readFileSync(dumpPath, "utf8");
const W = Number(process.env.W || 1600), H = Number(process.env.H || 900);

const page = `<!doctype html><html><body style="margin:0;background:#9cc3e6">
<script>${three}</script>
<script>
const dump = ${dump};
const VIEW = ${JSON.stringify(view || "top")};
const W = ${W}, H = ${H};
const renderer = new THREE.WebGLRenderer({ antialias: true, preserveDrawingBuffer: true });
renderer.setSize(W, H);
renderer.shadowMap.enabled = true;
document.body.appendChild(renderer.domElement);
const scene = new THREE.Scene();
scene.background = new THREE.Color(0x9cc3e6);
scene.add(new THREE.HemisphereLight(0xffffff, 0x556644, 1.0));
const sun = new THREE.DirectionalLight(0xffffff, 1.5);
sun.position.set(-200, 400, -260);
sun.castShadow = true;
sun.shadow.mapSize.set(4096, 4096);
const sc = sun.shadow.camera; sc.left = -420; sc.right = 420; sc.top = 420; sc.bottom = -420; sc.far = 1500;
scene.add(sun);

const MAT = Object.assign({
  Grass: [0.43, 0.59, 0.30], LeafyGrass: [0.33, 0.48, 0.24], Ground: [0.59, 0.48, 0.34],
  Sand: [0.70, 0.62, 0.46], Mud: [0.41, 0.35, 0.26], Rock: [0.52, 0.50, 0.48],
  Slate: [0.43, 0.42, 0.41], Cobblestone: [0.59, 0.56, 0.52], Water: [0.18, 0.44, 0.55],
  Glacier: [0.67, 0.83, 0.91], Snow: [0.92, 0.94, 0.96], Ice: [0.75, 0.86, 0.94],
}, dump.colors);
const box = new THREE.BoxGeometry(1, 1, 1);

// Terrain: one column per voxel layer that is not air.
(function terrain() {
  const v = dump.voxels;
  if (!v) return;
  const res = v.res, solid = [], water = [];
  for (let x = 0; x < v.mats.length; x++) {
    for (let y = 0; y < v.mats[x].length; y++) {
      for (let z = 0; z < v.mats[x][y].length; z++) {
        const m = v.mats[x][y][z], o = v.occ[x][y][z];
        if (m === "Air" || o <= 0) continue;
        const cx = v.min[0] + (x + 0.5) * res, cz = v.min[2] + (z + 0.5) * res;
        const y0 = v.min[1] + y * res, h = res * Math.max(0.15, o);
        (m === "Water" ? water : solid).push([cx, y0 + h / 2, cz, h, m]);
      }
    }
  }
  const add = (list, material) => {
    const mesh = new THREE.InstancedMesh(box, material, list.length);
    const mt = new THREE.Matrix4(), col = new THREE.Color();
    list.forEach((c, i) => {
      mt.makeScale(res, c[3], res).setPosition(c[0], c[1], c[2]);
      mesh.setMatrixAt(i, mt);
      const k = MAT[c[4]] || [1, 0, 1];
      col.setRGB(k[0], k[1], k[2]);
      mesh.setColorAt(i, col);
    });
    mesh.receiveShadow = true;
    scene.add(mesh);
  };
  add(solid, new THREE.MeshStandardMaterial({ roughness: 0.95 }));
  add(water, new THREE.MeshStandardMaterial({ roughness: 0.3, transparent: true, opacity: 0.8 }));
})();

// The ground outside the arena: the non-air fills, roughly.
for (const f of dump.fills) {
  if (f.mat === "Air") continue;
  const k = MAT[f.mat] || [1, 0, 1];
  const mat = new THREE.MeshStandardMaterial({ color: new THREE.Color(k[0], k[1], k[2]), roughness: 0.95,
    transparent: f.mat === "Water", opacity: f.mat === "Water" ? 0.8 : 1 });
  let m;
  if (f.kind === "ball") { m = new THREE.Mesh(new THREE.SphereGeometry(f.r, 16, 10), mat); }
  else if (f.kind === "block") { m = new THREE.Mesh(box, mat); m.scale.set(f.size[0], f.size[1], f.size[2]); }
  else if (f.kind === "cyl") { m = new THREE.Mesh(new THREE.CylinderGeometry(f.r, f.r, f.h, 24), mat); }
  else continue;
  m.position.set(f.at[0], f.at[1], f.at[2]);
  m.receiveShadow = true;
  scene.add(m);
}

// Parts, instanced by shape (transparent ones one by one).
function wedge() {
  const g = new THREE.BufferGeometry();
  const v = [-0.5,-0.5,-0.5, 0.5,-0.5,-0.5, 0.5,-0.5,0.5, -0.5,-0.5,0.5, -0.5,0.5,0.5, 0.5,0.5,0.5];
  const idx = [0,2,1, 0,3,2, 3,4,5, 3,5,2, 0,1,5, 0,5,4, 0,4,3, 1,2,5];
  g.setAttribute("position", new THREE.Float32BufferAttribute(v, 3));
  g.setIndex(idx); g.computeVertexNormals();
  return g;
}
const geos = {
  Block: box,
  Ball: new THREE.SphereGeometry(0.5, 16, 12),
  Cylinder: new THREE.CylinderGeometry(0.5, 0.5, 1, 16).rotateZ(Math.PI / 2),
  Wedge: wedge(),
};
const groups = {};
const matrixOf = (p) => {
  const c = p.cf;
  const m = new THREE.Matrix4().set(c[3], c[4], c[5], c[0], c[6], c[7], c[8], c[1], c[9], c[10], c[11], c[2], 0, 0, 0, 1);
  return m.multiply(new THREE.Matrix4().makeScale(p.size[0], p.size[1], p.size[2]));
};
for (const p of dump.parts) {
  const kind = p.class === "WedgePart" ? "Wedge" : (geos[p.shape] ? p.shape : "Block");
  if (p.transparency > 0.05 || p.material === "Glass") {
    const mat = new THREE.MeshStandardMaterial({ color: new THREE.Color(...p.color), transparent: true,
      opacity: Math.min(1 - p.transparency, 0.75), roughness: 0.4 });
    const m = new THREE.Mesh(geos[kind], mat);
    m.applyMatrix4(matrixOf(p));
    scene.add(m);
    continue;
  }
  const key = kind + (p.material === "Neon" ? ":neon" : "");
  (groups[key] = groups[key] || []).push(p);
}
for (const key in groups) {
  const list = groups[key];
  const neon = key.endsWith(":neon");
  const mat = new THREE.MeshStandardMaterial({ roughness: 0.8, emissive: neon ? 0x444444 : 0x000000 });
  const mesh = new THREE.InstancedMesh(geos[key.split(":")[0]], mat, list.length);
  const col = new THREE.Color();
  list.forEach((p, i) => {
    mesh.setMatrixAt(i, matrixOf(p));
    col.setRGB(p.color[0], p.color[1], p.color[2]);
    mesh.setColorAt(i, col);
  });
  mesh.castShadow = true; mesh.receiveShadow = true;
  scene.add(mesh);
}

let cam;
if (VIEW === "top") {
  const s = dump.half + 30;
  cam = new THREE.OrthographicCamera(-s * W / H, s * W / H, s, -s, 1, 3000);
  cam.position.set(0, 1200, 0.01);
  cam.up.set(0, 0, -1);
  cam.lookAt(0, 0, 0);
} else {
  const [, x, z, d, yawDeg] = VIEW.split(":");
  const dist = Number(d || 160), yaw = (Number(yawDeg || 0) * Math.PI) / 180, pitch = (55 * Math.PI) / 180;
  const look = new THREE.Vector3(-Math.sin(yaw) * Math.cos(pitch), -Math.sin(pitch), -Math.cos(yaw) * Math.cos(pitch));
  const target = new THREE.Vector3(Number(x), 0, Number(z));
  cam = new THREE.PerspectiveCamera(45, W / H, 0.5, 4000);
  cam.position.copy(target.clone().sub(look.clone().multiplyScalar(dist)));
  cam.lookAt(target);
}
renderer.render(scene, cam);
window.done = true;
</script></body></html>`;

(async () => {
  const browser = await chromium.launch({ args: ["--use-gl=swiftshader", "--enable-webgl", "--ignore-gpu-blocklist"] });
  const tab = await browser.newPage({ viewport: { width: W, height: H } });
  tab.on("pageerror", (e) => console.error("page error:", e.message));
  await tab.setContent(page);
  await tab.waitForFunction("window.done === true", null, { timeout: 240000 });
  await tab.screenshot({ path: outPath });
  await browser.close();
  console.log("-> " + outPath);
})();
