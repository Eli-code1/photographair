// A made-up room, taken through the app the way Eli's own recording goes: scan it with the iPad (the live miniature
// fills in at the bottom, vents get their box and check as they're seen, a look up finds the ones in the ceiling),
// Room Scanned, the model in Review in 3D, then Place Samplers and Vents with each sampler's own aim hint. Every scan
// makes a new room. Metres, floor at y = 0, centered like the app's world.
import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { CSS2DRenderer, CSS2DObject } from 'three/addons/renderers/CSS2DRenderer.js';
import { LineSegments2 } from 'three/addons/lines/LineSegments2.js';
import { LineSegmentsGeometry } from 'three/addons/lines/LineSegmentsGeometry.js';
import { LineMaterial } from 'three/addons/lines/LineMaterial.js';

const box = document.getElementById('demo');
// Everything shown on the iPad's screen lives in here, so the bezel can clip it as one.
const screen = document.createElement('div');
screen.className = 'screen';
box.appendChild(screen);
const scanButton = document.getElementById('demo-scan');
const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
const dark = window.matchMedia('(prefers-color-scheme: dark)').matches;

// The iPad screen's own pieces, laid over the 3D view.
function piece(cls, html = '') {
  const el = document.createElement('div');
  el.className = cls;
  el.innerHTML = html;
  el.hidden = true;
  screen.appendChild(el);
  return el;
}
const ui = {
  top: piece('ui-top'),
  toast: piece('ui-toast'),
  reticle: piece('ui-reticle'),
  panel: piece('ui-panel', '<p></p><div><span class="ui-btn">Cancel</span><span class="ui-btn primary">Place Sampler</span></div>'),
  card: piece('ui-card', '<div class="ui-check">&#10003;</div><h3>Room Scanned</h3><div class="ui-row"><span>Vents Kept</span><span class="n"></span></div><span class="ui-btn primary">Place Samplers and Vents</span>'),
  note: piece('ui-note', 'Keep people out of view, and anything with someone&rsquo;s information, like papers, screens and badges.'),
};
const say = (el, text) => { if (text === undefined) { el.hidden = true; return; } el.hidden = false; if (el === ui.panel) el.querySelector('p').textContent = text; else el.textContent = text; };

// ---------- A random room ----------
const rnd = (a, b) => a + Math.random() * (b - a);
const pick = (list) => list[Math.floor(Math.random() * list.length)];
const SIDES = ['south', 'north', 'west', 'east'];
const OUT = { south: [0, 0, -1], north: [0, 0, 1], west: [-1, 0, 0], east: [1, 0, 0] };
function makeRoom() {
  const W = +rnd(6, 10).toFixed(1), L = +rnd(5, 7.5).toFixed(1), H = +rnd(2.7, 3.1).toFixed(2);
  const along = (side, t, y, inset = 0) => {
    if (side === 'south') return [t, y, -L / 2 + inset];
    if (side === 'north') return [t, y, L / 2 - inset];
    if (side === 'west') return [-W / 2 + inset, y, t];
    return [W / 2 - inset, y, t];
  };
  const span = (side) => (side === 'south' || side === 'north' ? W : L);
  const doorSide = pick(SIDES);
  const winSide = pick(SIDES.filter((s) => s !== doorSide));
  const door = { side: doorSide, t: rnd(-span(doorSide) / 2 + 1, span(doorSide) / 2 - 1), w: 0.9, h: 2.1 };
  const win = { side: winSide, t: rnd(-span(winSide) / 2 + 1.2, span(winSide) / 2 - 1.2), w: rnd(1.2, 2.2), h: 1.2, y: 1.5 };

  const furniture = [];
  const tables = 1 + Math.floor(Math.random() * 3);
  for (let tries = 0; furniture.length < tables && tries < 100; tries++) {
    const f = { kind: 'table', x: rnd(-W / 2 + 1.6, W / 2 - 1.6), z: rnd(-L / 2 + 1.6, L / 2 - 1.6), w: rnd(1.2, 1.8), h: 0.75, d: rnd(0.7, 0.9) };
    if (furniture.every((g) => Math.abs(g.x - f.x) > 2 || Math.abs(g.z - f.z) > 1.4)) furniture.push(f);
  }
  const cabSide = pick(SIDES.filter((s) => s !== doorSide));
  const [cx, , cz] = along(cabSide, rnd(-span(cabSide) / 2 + 0.8, span(cabSide) / 2 - 0.8), 0, 0.3);
  const cabinet = { kind: 'cabinet', x: cx, z: cz, h: 1.8 };
  Object.assign(cabinet, cabSide === 'south' || cabSide === 'north' ? { w: 0.9, d: 0.45 } : { w: 0.45, d: 0.9 });
  furniture.push(cabinet);

  // Two to four supplies in the ceiling, one or two returns high on the walls.
  const vents = [];
  const supplies = 2 + Math.floor(Math.random() * 3);
  for (let tries = 0; vents.length < supplies && tries < 200; tries++) {
    const x = rnd(-W / 2 + 1, W / 2 - 1), z = rnd(-L / 2 + 1, L / 2 - 1);
    if (vents.every((v) => Math.hypot(v.x - x, v.z - z) > 1.6)) vents.push({ type: 'Supply', on: 'ceiling', x, y: H, z, w: 0.61, h: 0.61 });
  }
  const returnSides = SIDES.filter((s) => s !== doorSide).sort(() => Math.random() - 0.5);
  const returns = 1 + Math.floor(Math.random() * 2);
  for (let i = 0; i < returns; i++) {
    const side = returnSides[i];
    const [x, y, z] = along(side, rnd(-span(side) / 2 + 0.8, span(side) / 2 - 0.8), H - 0.45, 0.01);
    vents.push({ type: 'Return', on: side, x, y, z, w: 0.84, h: 0.3 });
  }

  // One Apollo, as in the recording, on a tripod in the open, away from the walls and vents.
  const samplers = [];
  for (let tries = 0; samplers.length < 1 && tries < 400; tries++) {
    const x = rnd(-W / 2 + 1.2, W / 2 - 1.2), z = rnd(-L / 2 + 1.2, L / 2 - 1.2);
    // Not where the iPad stands to scan (the middle of the room).
    const clear = Math.hypot(x, z) > 1.4 && vents.every((v) => Math.hypot(v.x - x, v.z - z) > 1.2)
      && samplers.every((s) => Math.hypot(s.x - x, s.z - z) > 1.8)
      && furniture.every((f) => Math.abs(f.x - x) > f.w / 2 + 0.4 || Math.abs(f.z - z) > f.d / 2 + 0.4);
    // The intake at about seated breathing height; the base (the bottom of its tripod mount) sits below it.
    if (clear) samplers.push({ kind: 'Apollo', x, z, intakeY: 1.1, tripod: true });
  }
  let n = 100 + Math.floor(Math.random() * 20);
  samplers.forEach((s) => { s.name = 'AE-' + (n += 1 + Math.floor(Math.random() * 3)); });
  return { W, L, H, door, win, furniture, vents, samplers, along, span };
}

// ---------- The scene ----------
const scene = new THREE.Scene();
const finalBg = new THREE.Color(dark ? 0x101214 : 0xf3f4f6), scanBg = new THREE.Color(0x0c0e11);
scene.background = scanBg.clone();
const camera = new THREE.PerspectiveCamera(55, 1, 0.05, 100);
const renderer = new THREE.WebGLRenderer({ antialias: true });
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
renderer.autoClear = false;
screen.appendChild(renderer.domElement);
const labels = new CSS2DRenderer();
labels.domElement.className = 'demo-labels';
screen.appendChild(labels.domElement);
for (const s of [scene]) {
  s.add(new THREE.HemisphereLight(0xffffff, 0x9aa0a8, 2.3));
  const sun = new THREE.DirectionalLight(0xffffff, 1.0);
  sun.position.set(5, 9, 4);
  s.add(sun);
}

// The live miniature at the bottom of the screen, like RoomPlan's while you scan.
const mini = new THREE.Scene();
mini.add(new THREE.HemisphereLight(0xffffff, 0x8f949c, 2.4));
const miniSun = new THREE.DirectionalLight(0xffffff, 1.1);
miniSun.position.set(3, 8, 5);
mini.add(miniSun);
const miniCam = new THREE.PerspectiveCamera(30, 1.6, 0.1, 100);

const controls = new OrbitControls(camera, labels.domElement);
controls.enableDamping = true;
controls.maxPolarAngle = Math.PI * 0.49;
controls.minDistance = 1.5;
controls.maxDistance = 24;
controls.enabled = false;

const cloudMaterial = new THREE.ShaderMaterial({
  uniforms: { progress: { value: 0 }, fade: { value: 1 }, scale: { value: 1 } },
  vertexColors: true, transparent: true, depthWrite: false,
  vertexShader: `
    attribute float reveal;
    uniform float progress; uniform float scale;
    varying vec3 vColor; varying float vShow; varying float vFresh;
    void main() {
      vColor = color;
      vShow = step(reveal, progress);
      vFresh = 1.0 - clamp((progress - reveal) * 12.0, 0.0, 1.0);
      vec4 mv = modelViewMatrix * vec4(position, 1.0);
      gl_PointSize = min((1.6 + 3.5 * vFresh) * scale * (5.0 / -mv.z), 6.0 * scale);
      gl_Position = projectionMatrix * mv;
    }`,
  fragmentShader: `
    uniform float fade;
    varying vec3 vColor; varying float vShow; varying float vFresh;
    void main() {
      if (vShow < 0.5) discard;
      vec2 d = gl_PointCoord - 0.5;
      if (dot(d, d) > 0.25) discard;
      gl_FragColor = vec4(mix(vColor, vec3(1.0), vFresh * 0.6), fade * (0.85 + 0.15 * vFresh));
    }`,
});

// The turn starts facing south and goes round once (0 to 0.5 of the scan, then the look up, then round again).
const LOOK_UP = [0.46, 0.62];
const turnOf = (x, z) => { let a = Math.atan2(x, -z); if (a < 0) a += Math.PI * 2; return a / (Math.PI * 2); };
const seenAt = (x, z) => turnOf(x, z) * LOOK_UP[0];

let room, cloud, model, camRoom, walls = [], liveEdges = [], minis = [], ventParts = [], samplerParts = [], roomLabels = [];

// What the iPad's camera sees while scanning: the room in made-up photos (textures/, fictional, no people or text).
// Review in 3D and the placing keep the plain model, as the app draws it.
const loader = new THREE.TextureLoader();
const photos = {}, waiting = {};
for (const name of ['floor', 'wall', 'ceiling', 'table-top', 'vent-supply', 'vent-return', 'door', 'window', 'cabinet-front']) {
  waiting[name] = [];
  // Copies made before the photo arrives are sent to the screen once it has.
  const tex = loader.load(`textures/${name}.jpg`, () => { waiting[name].forEach((t) => { t.needsUpdate = true; }); waiting[name] = []; });
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.anisotropy = 4;
  photos[name] = tex;
}
// A tiled photo: mirrored, so the tiles have no visible joins; `metres` is how much one tile covers.
function photo(name, w, h, metres) {
  const tex = photos[name].clone();
  // A copy is marked for the screen as it is made; one made before its photo arrives waits for it instead.
  if (photos[name].image) tex.needsUpdate = true;
  else { tex.version = 0; waiting[name].push(tex); }
  if (metres) {
    tex.wrapS = tex.wrapT = THREE.MirroredRepeatWrapping;
    tex.repeat.set(w / metres, h / metres);
  }
  return new THREE.MeshBasicMaterial({ map: tex, transparent: true, side: THREE.DoubleSide });
}
const INWARD_YAW = { south: 0, north: Math.PI, west: Math.PI / 2, east: -Math.PI / 2 };
function buildCamRoom(r) {
  camRoom = new THREE.Group();
  scene.add(camRoom);
  const plane = (mat, w, h, x, y, z, rx, ry) => {
    const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), mat);
    m.position.set(x, y, z);
    m.rotation.set(rx, ry, 0, 'YXZ');
    camRoom.add(m);
    return m;
  };
  // The photos sit 2 cm behind the surfaces the LiDAR points are on, so the points stay in front.
  const back = 0.02;
  plane(photo('floor', r.W, r.L, 2), r.W, r.L, 0, -back, 0, -Math.PI / 2, 0);
  plane(photo('ceiling', r.W, r.L, 2), r.W, r.L, 0, r.H + back, 0, Math.PI / 2, 0);
  for (const side of SIDES) {
    const [x, , z] = r.along(side, 0, 0, -back);
    plane(photo('wall', r.span(side), r.H, 2), r.span(side), r.H, x, r.H / 2, z, 0, INWARD_YAW[side]);
  }
  const onWallPhoto = (name, side, t, y, w, h) => {
    const [x, , z] = r.along(side, t, y, -back + 0.008);
    plane(photo(name), w, h, x, y, z, 0, INWARD_YAW[side]);
  };
  onWallPhoto('door', r.door.side, r.door.t, r.door.h / 2, r.door.w, r.door.h);
  onWallPhoto('window', r.win.side, r.win.t, r.win.y, r.win.w, r.win.h);
  for (const f of r.furniture) {
    let mats;
    if (f.kind === 'table') {
      const top = photo('table-top'), side = photo('table-top');
      side.color.setHex(0xb8b8b8);
      mats = [side, side, top, side, side, side];
    } else {
      const plain = new THREE.MeshBasicMaterial({ color: 0xc9a36d, transparent: true });
      const front = photo('cabinet-front');
      const inward = { south: 4, north: 5, west: 0, east: 1 }[f.side];
      mats = [plain, plain, plain, plain, plain, plain];
      mats[inward] = front;
    }
    const box = new THREE.Mesh(new THREE.BoxGeometry(f.w - 0.02, f.h - 0.02, f.d - 0.02), mats);
    box.position.set(f.x, f.h / 2, f.z);
    camRoom.add(box);
  }
  for (const v of r.vents) {
    if (v.on === 'ceiling') plane(photo('vent-supply'), v.w, v.h, v.x, r.H + back - 0.006, v.z, Math.PI / 2, 0);
    else onWallPhoto('vent-return', v.on, v.on === 'south' || v.on === 'north' ? v.x : v.z, v.y, v.w, v.h);
  }
  // The real Apollo is in the room the whole time, on its tripod. RoomPlan doesn't record it, so the scanned model
  // has no sampler until you place it.
  for (const p of samplerParts) {
    const real = samplerModel(p.s.kind, p.s.tripod, 0);
    real.position.copy(p.g.position);
    real.rotation.y = p.g.rotation.y;
    if (p.s.tripod) {
      const legMat = new THREE.MeshStandardMaterial({ color: 0x2c2d30, roughness: 0.6, metalness: 0.4 });
      const hub = 0.06, reach = 0.34, floor = -p.g.position.y;
      const column = new THREE.Mesh(new THREE.CylinderGeometry(0.011, 0.011, hub, 16), legMat);
      column.position.y = -hub / 2;
      real.add(column);
      for (let i = 0; i < 3; i++) {
        const a = (i / 3) * Math.PI * 2 + 0.5;
        const top = new THREE.Vector3(0, -hub, 0), foot = new THREE.Vector3(Math.sin(a) * reach, floor, Math.cos(a) * reach);
        const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.008, 0.007, top.distanceTo(foot), 12), legMat);
        leg.position.copy(top).add(foot).multiplyScalar(0.5);
        leg.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), foot.clone().sub(top).normalize());
        real.add(leg);
      }
    }
    real.userData.glow.visible = false;
    real.traverse((o) => { if (o.material) o.material.transparent = true; });
    camRoom.add(real);
    p.real = real;
  }
  camRoom.traverse((o) => { if (o.material) for (const m of [].concat(o.material)) m.userData.base = m.opacity; });
}
function setCamRoom(amount) {
  camRoom.visible = amount > 0;
  camRoom.traverse((o) => { if (o.material) for (const m of [].concat(o.material)) m.opacity = m.userData.base * amount; });
}

function disposeTree(root) {
  root.traverse((o) => { if (o.geometry) o.geometry.dispose(); if (o.material) o.material.dispose(); if (o.element) o.element.remove(); });
}
function clear() {
  if (cloud) { scene.remove(cloud); cloud.geometry.dispose(); }
  if (model) { disposeTree(model); scene.remove(model); }
  if (camRoom) {
    camRoom.traverse((o) => { if (o.geometry) o.geometry.dispose(); if (o.material) for (const m of [].concat(o.material)) { if (m.map) m.map.dispose(); m.dispose(); } });
    scene.remove(camRoom);
  }
  for (const e of liveEdges) { scene.remove(e.line); e.line.geometry.dispose(); }
  for (const m of minis) { mini.remove(m.mesh); disposeTree(m.mesh); }
  for (const v of ventParts) { scene.remove(v.outline, v.fill); disposeTree(v.outline); disposeTree(v.fill); v.check.element.remove(); }
  walls = []; liveEdges = []; minis = []; ventParts = []; samplerParts = []; roomLabels = [];
}

function makeCloud(r) {
  const pts = [], cols = [], reveal = [];
  const c = new THREE.Color();
  const add = (x, y, z, at) => {
    pts.push(x, y, z);
    reveal.push(Math.min(1, (at ?? seenAt(x, z)) + Math.random() * 0.015));
    c.setHSL(0.5 + 0.12 * (y / r.H), 0.8, 0.62);
    cols.push(c.r, c.g, c.b);
  };
  for (let i = 0; i < r.W * r.L * 280; i++) add(rnd(-r.W / 2, r.W / 2), 0, rnd(-r.L / 2, r.L / 2));
  for (const side of SIDES) {
    for (let i = 0; i < r.span(side) * r.H * 320; i++) {
      const t = rnd(-r.span(side) / 2, r.span(side) / 2), y = rnd(0, r.H);
      if (side === r.door.side && Math.abs(t - r.door.t) < r.door.w / 2 && y < r.door.h) continue;
      if (side === r.win.side && Math.abs(t - r.win.t) < r.win.w / 2 && Math.abs(y - r.win.y) < r.win.h / 2) continue;
      add(...r.along(side, t, y));
    }
  }
  // The ceiling only fills in once the iPad looks up.
  for (let i = 0; i < r.W * r.L * 90; i++) add(rnd(-r.W / 2, r.W / 2), r.H, rnd(-r.L / 2, r.L / 2), rnd(LOOK_UP[0] + 0.02, LOOK_UP[1]));
  for (const f of r.furniture) {
    for (let i = 0; i < 1500; i++) {
      const face = Math.floor(Math.random() * 5), u = rnd(-0.5, 0.5), v = rnd(-0.5, 0.5), cy = f.h / 2;
      if (face === 0) add(f.x + u * f.w, f.h, f.z + v * f.d);
      else if (face === 1) add(f.x + u * f.w, cy + v * f.h, f.z + f.d / 2);
      else if (face === 2) add(f.x + u * f.w, cy + v * f.h, f.z - f.d / 2);
      else if (face === 3) add(f.x + f.w / 2, cy + v * f.h, f.z + u * f.d);
      else add(f.x - f.w / 2, cy + v * f.h, f.z + u * f.d);
    }
  }
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(pts, 3));
  g.setAttribute('color', new THREE.Float32BufferAttribute(cols, 3));
  g.setAttribute('reveal', new THREE.Float32BufferAttribute(reveal, 1));
  return new THREE.Points(g, cloudMaterial);
}

const edgeColor = dark ? 0x9aa3ad : 0x4a5058;
function solid(parent, w, h, d, color, x, y, z, opacity = 1, edges = edgeColor) {
  const mesh = new THREE.Mesh(new THREE.BoxGeometry(w, h, d),
    new THREE.MeshStandardMaterial({ color, roughness: 0.9, transparent: true, opacity, side: THREE.DoubleSide }));
  mesh.position.set(x, y, z);
  mesh.material.userData.base = opacity;
  const lines = new THREE.LineSegments(new THREE.EdgesGeometry(mesh.geometry), new THREE.LineBasicMaterial({ color: edges, transparent: true }));
  lines.material.userData.base = 1;
  mesh.add(lines);
  parent.add(mesh);
  return mesh;
}
function label(parent, text, kind, x, y, z) {
  const el = document.createElement('div');
  el.className = 'demo-label ' + kind;
  el.textContent = text;
  el.style.opacity = 0;
  const o = new CSS2DObject(el);
  o.position.set(x, y, z);
  parent.add(o);
  return o;
}
const show = (o, on) => { (o.element || o).style.opacity = on ? 1 : 0; };
function onWall(r, side, t, y, w, h, thick) {
  const [x, , z] = r.along(side, t, y);
  return side === 'south' || side === 'north' ? { size: [w, h, thick], at: [x, y, z] } : { size: [thick, h, w], at: [x, y, z] };
}

// The Apollo's own aim hint from the app (SamplerCatalog): its air intake is the grille on the side with the logo.
const AIM = {
  Apollo: 'Aim at the grille on the side with the logo, not the one above the power jack. That’s the air intake.',
};

// ---------- The Apollo, as the app draws it ----------
// apollo.json is the app's own part list (SamplerCatalog+Apollo.swift, exported by compiling that file unchanged),
// and the shapes below are built the way the app's SamplerModelFactory.swift builds them. True size, in metres,
// origin at the middle of the base, +Z the logo face with the air intake.
const APOLLO = await fetch('apollo.json?v=13').then((r) => r.json());

function meshOf(positions, normals, indices) {
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  g.setAttribute('normal', new THREE.Float32BufferAttribute(normals, 3));
  g.setIndex(indices);
  return g;
}
const circle = (r, n) => Array.from({ length: n }, (_, i) => { const a = (i / n) * Math.PI * 2; return [r * Math.cos(a), r * Math.sin(a)]; });
const unit = (v) => { const l = Math.hypot(...v); return l > 1e-12 ? v.map((c) => c / l) : v.map(() => 0); };

// Every edge and corner rounded: each face is a grid pushed out from the inner box by the radius.
function roundedBoxShape(size, radius, bandSteps = 3) {
  const half = size.map((c) => c / 2), inner = half.map((c) => c - radius);
  const band = Array.from({ length: bandSteps }, (_, k) => radius * Math.tan(((k + 1) / bandSteps) * Math.PI / 4));
  const samples = (axis) => [...band.slice().reverse().map((b) => -inner[axis] - b), -inner[axis], inner[axis], ...band.map((b) => inner[axis] + b)];
  const P = [], N = [], I = [];
  for (let axis = 0; axis < 3; axis++) {
    const u = (axis + 1) % 3, v = (axis + 2) % 3, us = samples(u), vs = samples(v);
    for (const sign of [-1, 1]) {
      const base = P.length / 3;
      for (const vv of vs) for (const uu of us) {
        const p = [0, 0, 0]; p[axis] = sign * half[axis]; p[u] = uu; p[v] = vv;
        const core = p.map((c, i) => Math.max(-inner[i], Math.min(inner[i], c)));
        const n = unit(p.map((c, i) => c - core[i]));
        P.push(...core.map((c, i) => c + n[i] * radius)); N.push(...n);
      }
      const cols = us.length;
      for (let r = 0; r < vs.length - 1; r++) for (let c = 0; c < cols - 1; c++) {
        const a = base + r * cols + c, b = a + 1, cc = a + cols + 1, d = a + cols;
        I.push(...(sign > 0 ? [a, b, cc, a, cc, d] : [a, cc, b, a, d, cc]));
      }
    }
  }
  return meshOf(P, N, I);
}

// A rounded rectangle outline, counter-clockwise; straight edges split too, so a hole cut toward it stays round.
function roundedRectangle(hx, hy, radius, perCorner) {
  const r = Math.max(Math.min(radius, hx, hy), 0);
  const centers = [[hx - r, hy - r], [-hx + r, hy - r], [-hx + r, -hy + r], [hx - r, -hy + r]];
  const pts = [];
  centers.forEach((c, corner) => {
    for (let s = 0; s <= perCorner; s++) { const a = (corner + s / perCorner) * Math.PI / 2; pts.push([c[0] + r * Math.cos(a), c[1] + r * Math.sin(a)]); }
    const end = pts[pts.length - 1], nc = centers[(corner + 1) % 4], na = (corner + 1) * Math.PI / 2;
    const next = [nc[0] + r * Math.cos(na), nc[1] + r * Math.sin(na)];
    for (let s = 1; s < 6; s++) pts.push([end[0] + (next[0] - end[0]) * s / 6, end[1] + (next[1] - end[1]) * s / 6]);
  });
  return pts;
}

// A slab along Z, rounded-rectangle outline, front and back edges rounded over, each face with its round hole.
function roundedPrismShape(size, cornerRadius, edgeRadius, frontHole, backHole) {
  const half = size.map((c) => c / 2);
  const fillet = Math.max(Math.min(edgeRadius, half[2], cornerRadius), 0);
  const outline = roundedRectangle(half[0], half[1], cornerRadius, 12);
  const count = outline.length;
  const outward = outline.map((_, i) => {
    const a = outline[(i + count - 1) % count], b = outline[(i + 1) % count], e = [b[0] - a[0], b[1] - a[1]], l = Math.hypot(...e);
    return l > 1e-7 ? [e[1] / l, -e[0] / l] : [0, 0];
  });
  const steps = fillet > 0 ? 4 : 1, rings = [];
  for (let s = steps; s >= 0; s--) { const a = (s / steps) * Math.PI / 2; rings.push([-half[2] + fillet - fillet * Math.sin(a), fillet * (1 - Math.cos(a)), Math.cos(a), -Math.sin(a)]); }
  for (let s = 0; s <= steps; s++) { const a = (s / steps) * Math.PI / 2; rings.push([half[2] - fillet + fillet * Math.sin(a), fillet * (1 - Math.cos(a)), Math.cos(a), Math.sin(a)]); }
  const P = [], N = [], I = [];
  for (const [z, inset, side, face] of rings) outline.forEach((p, i) => {
    const n = outward[i];
    P.push(p[0] - n[0] * inset, p[1] - n[1] * inset, z); N.push(...unit([n[0] * side, n[1] * side, face]));
  });
  for (let r = 0; r < rings.length - 1; r++) for (let i = 0; i < count; i++) {
    const a = r * count + i, b = r * count + ((i + 1) % count), c = b + count, d = a + count;
    I.push(a, b, c, a, c, d);
  }
  for (const [ring, z, f] of [[0, -half[2], -1], [rings.length - 1, half[2], 1]]) {
    const center = P.length / 3;
    P.push(0, 0, z); N.push(0, 0, f);
    const start = P.length / 3;
    for (let i = 0; i < count; i++) { const k = (ring * count + i) * 3; P.push(P[k], P[k + 1], P[k + 2]); N.push(0, 0, f); }
    const hole = f > 0 ? frontHole : backHole;
    if (hole[2] > 0) {
      const inner = P.length / 3;
      for (let i = 0; i < count; i++) {
        const k = (ring * count + i) * 3, dir = unit([P[k] - hole[0], P[k + 1] - hole[1]]);
        P.push(hole[0] + dir[0] * hole[2], hole[1] + dir[1] * hole[2], z); N.push(0, 0, f);
      }
      for (let i = 0; i < count; i++) {
        const a = start + i, b = start + ((i + 1) % count), c = inner + ((i + 1) % count), d = inner + i;
        I.push(...(f > 0 ? [a, b, c, a, c, d] : [a, c, b, a, d, c]));
      }
      continue;
    }
    for (let i = 0; i < count; i++) { const a = start + i, b = start + ((i + 1) % count); I.push(...(f > 0 ? [center, a, b] : [center, b, a])); }
  }
  return meshOf(P, N, I);
}

// A cone band from the outer edge at the front to the inner edge `depth` behind it: the face dishing in to the grille.
function bevelRingShape(innerRadius, outerRadius, depth, segments = 48) {
  const outer = circle(outerRadius, segments), inner = circle(innerRadius, segments);
  const slope = depth / Math.max(outerRadius - innerRadius, 1e-5);
  const P = [], N = [], I = [];
  for (let i = 0; i < segments; i++) {
    const d = unit(outer[i]), n = unit([-d[0] * slope, -d[1] * slope, 1]);
    P.push(outer[i][0], outer[i][1], depth / 2, inner[i][0], inner[i][1], -depth / 2); N.push(...n, ...n);
  }
  // Wound so its front is the side its normals face (+Z); the app draws it with culling off, which looks the same.
  for (let i = 0; i < segments; i++) { const nx = (i + 1) % segments, a = i * 2, b = a + 1, c = nx * 2 + 1, d = nx * 2; I.push(a, c, b, a, d, c); }
  return meshOf(P, N, I);
}

// The fan grille: a hub, a rim band, and slats that curve from hub to rim, gaps as wide as the slats.
function swirlGrilleShape(hubRadius, outerRadius, slatCount, sweep, thickness) {
  const front = thickness / 2, rimInner = outerRadius - 0.0018, P = [], N = [], I = [];
  const quad = (a, b, c, d) => { const k = P.length / 3; for (const q of [a, b, c, d]) { P.push(q[0], q[1], front); N.push(0, 0, 1); } I.push(k, k + 1, k + 2, k, k + 2, k + 3); };
  const hub = circle(hubRadius, 40), rimOut = circle(outerRadius, 40), rimIn = circle(rimInner, 40);
  P.push(0, 0, front); N.push(0, 0, 1);
  for (const q of hub) { P.push(q[0], q[1], front); N.push(0, 0, 1); }
  for (let i = 0; i < 40; i++) I.push(0, 1 + i, 1 + ((i + 1) % 40));
  for (let i = 0; i < 40; i++) quad(rimIn[i], rimOut[i], rimOut[(i + 1) % 40], rimIn[(i + 1) % 40]);
  const pitch = (Math.PI * 2) / slatCount, hw = pitch / 4, steps = 6;
  const at = (r, a) => [r * Math.cos(a), r * Math.sin(a)];
  for (let s = 0; s < slatCount; s++) for (let k = 0; k < steps; k++) {
    const t0 = k / steps, t1 = (k + 1) / steps;
    const r0 = hubRadius * 0.9 + (rimInner + 0.0005 - hubRadius * 0.9) * t0, r1 = hubRadius * 0.9 + (rimInner + 0.0005 - hubRadius * 0.9) * t1;
    const a0 = s * pitch + sweep * t0, a1 = s * pitch + sweep * t1;
    quad(at(r0, a0 - hw), at(r1, a1 - hw), at(r1, a1 + hw), at(r0, a0 + hw));
  }
  return meshOf(P, N, I);
}

function partShape(s) {
  if (s.type === 'box') return s.cornerRadius > 0 ? roundedBoxShape(s.size, Math.min(s.cornerRadius, Math.min(...s.size) / 2)) : new THREE.BoxGeometry(...s.size);
  if (s.type === 'cylinder') return new THREE.CylinderGeometry(s.radius, s.radius, s.height, 32);
  if (s.type === 'sphere') return new THREE.SphereGeometry(s.radius, 24, 16);
  if (s.type === 'roundedPrism') return roundedPrismShape(s.size, s.cornerRadius, s.edgeRadius, s.frontHole, s.backHole);
  if (s.type === 'bevelRing') return bevelRingShape(s.innerRadius, s.outerRadius, s.depth);
  if (s.type === 'swirlGrille') return swirlGrilleShape(s.hubRadius, s.outerRadius, s.slatCount, s.sweepRadians, s.thickness);
  return null;
}

// The app's stand under a sampler on a tripod (ReviewStandPole in ReviewPlacementGhost.swift): a quiet grey pole
// from the middle of the base to the floor, with a small round foot.
const STAND = { color: 0x8c8c8c, roughness: 0.9, poleRadius: 0.008, footRadius: 0.06, footHeight: 0.006 };

function samplerModel(kind, onTripod, baseHeight) {
  const drawing = onTripod ? APOLLO.onTripod : APOLLO.onSurface;
  const g = new THREE.Group(), device = new THREE.Group();
  g.add(device);
  for (const part of drawing.parts) {
    const geometry = partShape(part.shape);
    if (!geometry) continue;
    const mesh = new THREE.Mesh(geometry, new THREE.MeshStandardMaterial({
      color: part.color, roughness: part.roughness, metalness: part.metallic,
      transparent: part.opacity < 1, opacity: part.opacity, side: THREE.DoubleSide,
    }));
    mesh.name = part.name;
    mesh.position.set(...part.position);
    if (part.rotationRadians) mesh.quaternion.setFromAxisAngle(new THREE.Vector3(...part.rotationAxis).normalize(), part.rotationRadians);
    device.add(mesh);
  }
  let pole = null;
  if (onTripod && baseHeight > 0) {
    const standMat = new THREE.MeshStandardMaterial({ color: STAND.color, roughness: STAND.roughness });
    pole = new THREE.Mesh(new THREE.CylinderGeometry(STAND.poleRadius, STAND.poleRadius, 1, 24), standMat);
    const foot = new THREE.Mesh(new THREE.CylinderGeometry(STAND.footRadius, STAND.footRadius, STAND.footHeight, 40), standMat);
    foot.position.y = -baseHeight;
    g.add(pole, foot);
  }
  const intake = new THREE.Vector3(...drawing.intakePoint);
  // The demo's own mark at the air intake once the sampler is saved, small enough to leave the grille in view.
  const glow = new THREE.Mesh(new THREE.SphereGeometry(0.008, 16, 12), new THREE.MeshBasicMaterial({ color: 0x3fd0c8, transparent: true }));
  glow.position.copy(intake).add(new THREE.Vector3(0, 0, 0.003));
  device.add(glow);
  g.userData = { glow, intake, device, pole, baseHeight, height: drawing.boundingSize[1] };
  showAtSize(g, 1);
  return g;
}

// True size up close. Seen from across the room a 12 cm Apollo is a few pixels, so the demo draws it up to three
// times bigger from far away (same proportions), growing about its air intake so the intake stays where it was
// placed; the pole still reaches the floor.
const FAR_SIZE = 3;
function showAtSize(g, k) {
  const { device, intake, pole, baseHeight } = g.userData;
  device.scale.setScalar(k);
  device.position.copy(intake).multiplyScalar(1 - k);
  if (pole) {
    const top = intake.y * (1 - k), bottom = -baseHeight;
    pole.scale.y = Math.max(top - bottom, 0.001);
    pole.position.y = (top + bottom) / 2;
  }
  g.userData.size = k;
}

// A white RoomPlan outline: a rectangle on a wall (`side`, centered at `t` along it and `y` up), or a box.
// RoomPlan's lines are a couple of points wide, wider than WebGL's one-pixel lines, so these are fat lines.
const liveLine = new LineMaterial({ color: 0xffffff, linewidth: 2.2, transparent: true, opacity: 0.95 });
function addLive(geometry, x, y, z, yaw, at) {
  const line = new LineSegments2(new LineSegmentsGeometry().fromEdgesGeometry(geometry), liveLine);
  geometry.dispose();
  line.position.set(x, y, z);
  line.rotation.y = yaw;
  line.visible = false;
  scene.add(line);
  liveEdges.push({ line, at });
}
function whiteOutline(w, h, side, t, y, at, inset = 0.01) {
  const [x, , z] = room.along(side, t, y, inset);
  addLive(new THREE.EdgesGeometry(new THREE.PlaneGeometry(w, h)), x, y, z, INWARD_YAW[side], at);
}
function whiteBox(f, at) {
  addLive(new THREE.EdgesGeometry(new THREE.BoxGeometry(f.w + 0.02, f.h + 0.02, f.d + 0.02)), f.x, f.h / 2, f.z, 0, at);
}

function buildRoom(r) {
  model = new THREE.Group();
  scene.add(model);
  solid(model, r.W, 0.02, r.L, dark ? 0x2a2e33 : 0xd9dce0, 0, -0.01, 0);
  const miniMat = () => new THREE.MeshStandardMaterial({ color: 0xffffff, roughness: 0.85, transparent: true });
  const addMini = (w, h, d, x, y, z, at) => {
    const m = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), miniMat());
    m.position.set(x, y, z);
    m.add(new THREE.LineSegments(new THREE.EdgesGeometry(m.geometry), new THREE.LineBasicMaterial({ color: 0xb8bcc2 })));
    m.visible = false;
    mini.add(m);
    minis.push({ mesh: m, at });
  };
  addMini(r.W, 0.02, r.L, 0, 0, 0, 0.02);
  for (const side of SIDES) {
    const p = onWall(r, side, 0, r.H / 2, r.span(side), r.H, 0.06);
    walls.push({ mesh: solid(model, ...p.size, 0xfafafa, ...p.at), out: new THREE.Vector3(...OUT[side]) });
    const at = seenAt(p.at[0], p.at[2]);
    addMini(...p.size, ...p.at, at);
    // RoomPlan's thin white outline of the wall, drawn over the camera picture once the iPad has seen it.
    whiteOutline(r.span(side), r.H, side, 0, r.H / 2, at);
  }
  const seenOnWall = (side, t) => { const [x, , z] = r.along(side, t, 0); return seenAt(x, z) + 0.01; };
  whiteOutline(r.door.w, r.door.h, r.door.side, r.door.t, r.door.h / 2, seenOnWall(r.door.side, r.door.t), 0.014);
  whiteOutline(r.win.w, r.win.h, r.win.side, r.win.t, r.win.y, seenOnWall(r.win.side, r.win.t), 0.014);
  for (const f of r.furniture) whiteBox(f, seenAt(f.x, f.z) + 0.01);
  const d = onWall(r, r.door.side, r.door.t, r.door.h / 2, r.door.w, r.door.h, 0.08);
  solid(model, ...d.size, 0x8a6a4a, ...d.at);
  const w = onWall(r, r.win.side, r.win.t, r.win.y, r.win.w, r.win.h, 0.08);
  solid(model, ...w.size, 0x8fc3e8, ...w.at, 0.7);
  roomLabels.push(label(model, 'Door', 'plain', d.at[0], r.door.h + 0.25, d.at[2]), label(model, 'Window', 'plain', w.at[0], r.win.y + r.win.h / 2 + 0.25, w.at[2]));
  for (const f of r.furniture) {
    solid(model, f.w, f.h, f.d, f.kind === 'table' ? 0xb9a58a : 0xa7adb5, f.x, f.h / 2, f.z);
    addMini(f.w, f.h, f.d, f.x, f.h / 2, f.z, seenAt(f.x, f.z));
    // The label sits at a corner, so a sampler on a table keeps its own label clear.
    roomLabels.push(label(model, f.kind === 'table' ? 'Table' : 'Storage', 'plain small', f.x - f.w / 2 + 0.15, f.h + 0.12, f.z + f.d / 2 - 0.1));
  }

  r.vents.forEach((v, i) => {
    const color = v.type === 'Supply' ? 0x2a6fdb : 0xc8323f;
    const wallish = v.on === 'south' || v.on === 'north';
    const flat = v.on === 'ceiling' ? [v.w, 0.03, v.h] : wallish ? [v.w, v.h, 0.03] : [0.03, v.h, v.w];
    const ring = v.on === 'ceiling' ? [v.w + 0.16, 0.04, v.h + 0.16] : wallish ? [v.w + 0.16, v.h + 0.16, 0.04] : [0.04, v.h + 0.16, v.w + 0.16];
    const pos = new THREE.Vector3(v.x, v.on === 'ceiling' ? v.y - 0.02 : v.y, v.z);
    const mesh = new THREE.Mesh(new THREE.BoxGeometry(...flat), new THREE.MeshStandardMaterial({ color, emissive: color, emissiveIntensity: 0.25, transparent: true }));
    mesh.position.copy(pos);
    model.add(mesh);
    // During the scan: the app's teal box and check on the vent as soon as it's seen.
    const outline = new THREE.LineSegments(new THREE.EdgesGeometry(new THREE.BoxGeometry(...ring)), new THREE.LineBasicMaterial({ color: 0x2fc4b2, transparent: true }));
    outline.position.copy(pos);
    const fill = new THREE.Mesh(new THREE.BoxGeometry(...ring), new THREE.MeshBasicMaterial({ color: 0x2fc4b2, transparent: true, opacity: 0.22, depthWrite: false }));
    fill.position.copy(pos);
    scene.add(outline, fill);
    const check = label(scene, '✓', 'check', pos.x, pos.y + (v.on === 'ceiling' ? -0.12 : 0.28), pos.z);
    const lx = v.on === 'east' ? v.x - 0.15 : v.on === 'west' ? v.x + 0.15 : v.x;
    const lz = v.on === 'north' ? v.z - 0.15 : v.on === 'south' ? v.z + 0.15 : v.z;
    const name = label(model, v.type, 'vent', lx, v.on === 'ceiling' ? v.y - 0.3 : v.y + 0.35, lz);
    const at = v.on === 'ceiling' ? LOOK_UP[0] + 0.04 + 0.1 * (i / Math.max(1, r.vents.length)) : seenAt(v.x, v.z) + 0.01;
    ventParts.push({ mesh, outline, fill, check, name, at });
  });

  r.samplers.forEach((s) => {
    // The grille faces the way the iPad aimed from (as the app stores it): here from the corner Review in 3D looks
    // from, so the logo side and its grille face you in both the close-up and the overview.
    const size = Math.max(r.W, r.L);
    const facing = new THREE.Vector3(size * 0.68 * 1.3 - s.x, 0, size * 0.82 * 1.3 - s.z).normalize();
    const intakeAboveBase = (s.tripod ? APOLLO.onTripod : APOLLO.onSurface).intakePoint[1];
    const base = s.intakeY - intakeAboveBase;
    const g = samplerModel(s.kind, s.tripod, base);
    g.rotation.y = Math.atan2(facing.x, facing.z);
    g.position.set(s.x, base, s.z);
    model.add(g);
    const intakeWorld = g.userData.intake.clone().applyAxisAngle(new THREE.Vector3(0, 1, 0), g.rotation.y).add(g.position);
    const tag = label(model, `${s.name}`, 'sampler', s.x, base + g.userData.height + 0.02, s.z);
    tag.userData.overIntake = g.userData.height - g.userData.intake.y;
    samplerParts.push({ g, tag, s, intakeWorld, facing });
  });
}

function setModel(amount) {
  model.visible = amount > 0;
  model.traverse((o) => {
    if (!o.material) return;
    if (o.material.userData.base === undefined) o.material.userData.base = o.material.opacity;
    o.material.opacity = o.material.userData.base * amount;
  });
  roomLabels.forEach((o) => show(o, amount > 0.9));
  ventParts.forEach((p) => { p.mesh.visible = false; show(p.name, false); });
  samplerParts.forEach((p) => { p.g.visible = false; show(p.tag, false); });
  modelAmount = amount;
}
// Placing happens in the camera view, as in the app: the model fades out and back in without changing what's shown.
let modelAmount = 1;
function fadeModel(amount) {
  model.visible = true;
  model.traverse((o) => { if (o.material && o.material.userData.base !== undefined) o.material.opacity = o.material.userData.base * amount; });
  // A placed sampler is the app's drawing over the real one, so it stays solid in the camera view.
  samplerParts.forEach((p) => p.g.traverse((o) => { if (o.material && o.material.userData.base !== undefined) o.material.opacity = o.material.userData.base; }));
  modelAmount = amount;
}
function toCameraView(e) {
  setCamRoom(e);
  fadeModel(1 - e);
  scene.background.copy(finalBg).lerp(scanBg, e);
}

// ---------- The story ----------
const T = { start: 1.2, scan: 11, processing: 1.4, scanned: 2.2, build: 2.2, perVent: 0.45, travel: 1.4, aim: 1.9, saved: 1.1 };
const ease = (x) => (x < 0.5 ? 2 * x * x : 1 - Math.pow(-2 * x + 2, 2) / 2);
let state = 'idle', t0 = 0, placing = 0;
const from = new THREE.Vector3(), fromTarget = new THREE.Vector3(), to = new THREE.Vector3(), toTarget = new THREE.Vector3(0, 0.9, 0), overviewAt = new THREE.Vector3();

function frameRoom() {
  const size = Math.max(room.W, room.L);
  overviewAt.set(size * 0.68, size * 0.66, size * 0.82).multiplyScalar(Math.min(1.7, Math.max(1, 1.2 / camera.aspect)));
  miniCam.position.set(size * 1.25, size * 1.45, size * 1.65);
  miniCam.lookAt(0, 0, 0);
}

function newRoom() {
  clear();
  room = makeRoom();
  buildRoom(room);
  buildCamRoom(room);
  setCamRoom(1);
  ventParts.forEach((p) => { p.outline.visible = false; p.fill.visible = false; show(p.check, false); });
  setModel(0);
  frameRoom();
}

function allUi(off) { for (const k in ui) ui[k].hidden = true; if (!off) return; }

function startScan() {
  newRoom();
  allUi();
  state = 'start';
  t0 = performance.now() / 1000;
  cloudMaterial.uniforms.progress.value = 0;
  cloudMaterial.uniforms.fade.value = 1;
  scene.background.copy(scanBg);
  controls.enabled = false;
  box.classList.add('scanning');
  say(ui.top, 'Starting the camera');
  ui.note.hidden = false;
  scanButton.disabled = true;
  scanButton.textContent = 'Scanning…';
  if (reduceMotion) finish();
}

function finish() {
  state = 'done';
  allUi();
  cloudMaterial.uniforms.progress.value = 1;
  cloudMaterial.uniforms.fade.value = 0.08;
  setCamRoom(0);
  setModel(1);
  liveEdges.forEach((e) => { e.line.visible = false; });
  ventParts.forEach((p) => { p.mesh.visible = true; p.mesh.material.opacity = 1; p.outline.visible = true; p.fill.visible = false; show(p.check, false); show(p.name, true); });
  samplerParts.forEach((p) => { p.g.visible = true; p.g.userData.glow.visible = true; p.g.userData.glow.scale.setScalar(1); show(p.tag, true); });
  scene.background.copy(finalBg);
  box.classList.remove('scanning');
  camera.position.copy(overviewAt);
  controls.target.copy(toTarget);
  controls.enabled = true;
  scanButton.disabled = false;
  scanButton.textContent = 'Scan a New Room';
}
scanButton.addEventListener('click', startScan);

// Where the camera goes to aim at a sampler's intake.
function aimPose(p) {
  // Arm's length from the grille, a little above it and a little to one side, as you hold the iPad to aim.
  const back = 0.45;
  const toIpad = p.facing.clone().applyAxisAngle(new THREE.Vector3(0, 1, 0), 0.38);
  const pos = p.intakeWorld.clone().addScaledVector(toIpad, back);
  pos.y = p.intakeWorld.y + 0.07;
  return { pos, target: p.intakeWorld.clone() };
}

function tween(e) {
  camera.position.lerpVectors(from, to, e);
  controls.target.lerpVectors(fromTarget, toTarget, e);
}
function go(position, target) {
  from.copy(camera.position); fromTarget.copy(controls.target);
  to.copy(position); toTarget.copy(target);
}

function frame() {
  const now = performance.now() / 1000, t = now - t0;
  if (state === 'start') {
    camera.position.set(0, 1.5, 0.4);
    controls.target.set(0, 1.3, -4);
    if (t >= T.start) { state = 'scan'; t0 = now; say(ui.top); }
  } else if (state === 'scan') {
    const p = Math.min(1, t / T.scan);
    cloudMaterial.uniforms.progress.value = p;
    // Round the walls once, look up at the ceiling, then a last look round.
    const a = p < LOOK_UP[0] ? (p / LOOK_UP[0]) * Math.PI * 2 : p < LOOK_UP[1] ? Math.PI * 2 : Math.PI * 2 + ((p - LOOK_UP[1]) / (1 - LOOK_UP[1])) * Math.PI * 1.2;
    const up = p < LOOK_UP[0] ? 0 : p < LOOK_UP[1] ? Math.sin(((p - LOOK_UP[0]) / (LOOK_UP[1] - LOOK_UP[0])) * Math.PI) : 0;
    camera.position.set(Math.sin(a) * -0.4, 1.5 + Math.sin(a * 3) * 0.04, Math.cos(a) * 0.4);
    controls.target.set(Math.sin(a) * 4 * (1 - 0.75 * up), 1.3 + 3.2 * up, -Math.cos(a) * 4 * (1 - 0.75 * up));
    say(ui.top, p > LOOK_UP[0] - 0.03 && p < LOOK_UP[1] ? 'Look up at the ceiling once so the app can find the vents up there.' : undefined);
    liveEdges.forEach((e) => { e.line.visible = p > e.at; });
    minis.forEach((m) => { m.mesh.visible = p > m.at; });
    ventParts.forEach((v) => {
      const k = Math.max(0, Math.min(1, (p - v.at) / 0.025));
      v.outline.visible = v.fill.visible = k > 0;
      v.outline.scale.setScalar(1 + 0.8 * (1 - ease(k)));
      v.outline.material.opacity = k;
      show(v.check, k >= 1);
    });
    if (p >= 1) { state = 'processing'; t0 = now; say(ui.top, 'Processing room scan…'); }
  } else if (state === 'processing') {
    if (t >= T.processing) {
      state = 'scanned'; t0 = now;
      allUi();
      ui.card.querySelector('.n').textContent = ventParts.length;
      ui.card.hidden = false;
    }
  } else if (state === 'scanned') {
    if (t >= T.scanned) {
      state = 'build'; t0 = now;
      ui.card.hidden = true;
      box.classList.remove('scanning');
      liveEdges.forEach((e) => { e.line.visible = false; });
      ventParts.forEach((v) => { v.fill.visible = false; show(v.check, false); });
      go(overviewAt, new THREE.Vector3(0, 0.9, 0));
      say(ui.top, 'Review in 3D');
    }
  } else if (state === 'build') {
    const e = ease(Math.min(1, t / T.build));
    tween(e);
    cloudMaterial.uniforms.fade.value = 1 - 0.92 * e;
    setCamRoom(1 - e);
    setModel(e);
    scene.background.copy(scanBg).lerp(finalBg, e);
    if (t >= T.build) { state = 'vents'; t0 = now; }
  } else if (state === 'vents') {
    ventParts.forEach((v, i) => {
      const k = Math.max(0, Math.min(1, (t - i * T.perVent) / 0.35));
      v.mesh.visible = k > 0;
      v.mesh.material.opacity = k;
      show(v.name, k >= 1);
    });
    if (t >= ventParts.length * T.perVent + 0.8) {
      state = samplerParts.length ? 'travel' : 'back'; t0 = now; placing = 0;
      say(ui.top, 'Place Samplers and Vents');
      // Not drawn until it's placed: the iPad's camera shows the real one.
      samplerParts.forEach((p) => { p.g.visible = false; p.g.userData.glow.visible = false; });
      if (samplerParts.length) {
        box.classList.add('scanning');
        // Room labels belong to the overview. Keep the aiming view clear around the intake.
        roomLabels.forEach((o) => show(o, false));
        ventParts.forEach((p) => show(p.name, false));
        const pose = aimPose(samplerParts[0]);
        go(pose.pos, pose.target);
      }
    }
  } else if (state === 'travel') {
    const e = ease(Math.min(1, t / T.travel));
    tween(e);
    if (placing === 0) toCameraView(e);
    if (t >= T.travel) { state = 'aim'; t0 = now; ui.reticle.hidden = false; say(ui.panel, AIM[samplerParts[placing].s.kind]); }
  } else if (state === 'aim') {
    // The panel stays up long enough to read; then Place Sampler.
    if (t >= T.aim + AIM[samplerParts[placing].s.kind].length * 0.012) {
      ui.panel.querySelector('.primary').classList.add('pressed');
      state = 'saved'; t0 = now;
      const p = samplerParts[placing];
      // The app's drawing lands on the real Apollo.
      p.g.visible = true;
      p.g.userData.glow.visible = true;
      p.real.userData.device.visible = false;
      say(ui.toast, `Saved: ${p.s.kind} ${p.s.name}`);
    }
  } else if (state === 'saved') {
    const p = samplerParts[placing];
    p.g.userData.glow.scale.setScalar(1 + 2 * Math.max(0, 1 - t / 0.6));
    show(p.tag, t > 0.3);
    if (t >= T.saved) {
      ui.panel.querySelector('.primary').classList.remove('pressed');
      ui.panel.hidden = true; ui.reticle.hidden = true; ui.toast.hidden = true;
      placing += 1;
      t0 = now;
      if (placing < samplerParts.length) { state = 'travel'; const pose = aimPose(samplerParts[placing]); go(pose.pos, pose.target); }
      else { state = 'back'; go(overviewAt, new THREE.Vector3(0, 0.9, 0)); say(ui.top); box.classList.remove('scanning'); }
    }
  } else if (state === 'back') {
    const e = ease(Math.min(1, t / T.travel));
    tween(e);
    if (samplerParts.length) toCameraView(1 - e);
    if (t >= T.travel) finish();
  } else if (state === 'done') {
    const pulse = 0.5 + 0.5 * Math.sin(now * 3);
    samplerParts.forEach((s) => { s.g.userData.glow.material.opacity = 0.4 + 0.6 * pulse; });
  }
  // Walls between the camera and the room fade, so you can always see inside: a wall fades while the camera is on
  // its outer side. Inside the room (the close-up at the sampler) every wall stays.
  if (model && model.visible && !['start', 'scan', 'processing', 'scanned'].includes(state)) {
    const amount = state === 'build' ? ease(Math.min(1, t / T.build)) : modelAmount;
    walls.forEach((w) => { w.mesh.material.opacity = (camera.position.dot(w.out) > w.mesh.position.dot(w.out) - 0.05 ? 0.05 : 1) * amount; });
  }
  // Only you move the camera once the story is done. Before that the story moves it, and the orbit's floor limit
  // would lift a camera that looks up at the ceiling above the room.
  if (controls.enabled) controls.update();
  samplerParts.forEach((p) => {
    const k = THREE.MathUtils.clamp(camera.position.distanceTo(p.intakeWorld) / 3, 1, FAR_SIZE);
    if (Math.abs(k - p.g.userData.size) < 1e-4) return;
    showAtSize(p.g, k);
    p.tag.position.y = p.intakeWorld.y + p.tag.userData.overIntake * k + 0.02;
  });
  camera.lookAt(controls.target);

  const w = box.clientWidth, h = box.clientHeight;
  renderer.setViewport(0, 0, w, h);
  renderer.setScissorTest(false);
  renderer.clear();
  renderer.render(scene, camera);
  if (['scan', 'processing'].includes(state)) {
    // The miniature turns slowly at the bottom of the screen.
    const mw = Math.round(w * 0.28), mh = Math.round(mw / 1.6);
    const mx = Math.round((w - mw) / 2), my = 62;
    miniCam.aspect = mw / mh;
    miniCam.updateProjectionMatrix();
    mini.rotation.y = now * 0.25;
    renderer.setScissorTest(true);
    renderer.setScissor(mx, my, mw, mh);
    renderer.setViewport(mx, my, mw, mh);
    renderer.clearDepth();
    renderer.render(mini, miniCam);
    renderer.setScissorTest(false);
  }
  labels.render(scene, camera);
  requestAnimationFrame(frame);
}

function resize() {
  const w = box.clientWidth, h = box.clientHeight;
  renderer.setSize(w, h);
  labels.setSize(w, h);
  camera.aspect = w / h;
  camera.updateProjectionMatrix();
  liveLine.resolution.set(w, h);
  cloudMaterial.uniforms.scale.value = h / 420;
  if (room) { frameRoom(); if (state === 'done') camera.position.copy(overviewAt); }
}
new ResizeObserver(resize).observe(box);
resize();

// Before the first scan: the iPad's view of a dark room, ready to go.
newRoom();
camera.position.set(0, 1.5, 0.4);
controls.target.set(0, 1.3, -4);
box.classList.add('scanning');
requestAnimationFrame(frame);
new IntersectionObserver((entries, seen) => {
  if (entries.some((e) => e.isIntersecting)) { seen.disconnect(); if (state === 'idle') startScan(); }
}, { threshold: 0.5 }).observe(box);
