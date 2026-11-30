// A made-up room, taken through the app the way Eli's own recording goes: scan it with the iPad (the live miniature
// fills in at the bottom, vents get their box and check as they're seen, a look up finds the ones in the ceiling),
// Room Scanned, the model in Review in 3D, then Place Samplers and Vents with each sampler's own aim hint. Every scan
// makes a new room. Metres, floor at y = 0, centered like the app's world.
import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { CSS2DRenderer, CSS2DObject } from 'three/addons/renderers/CSS2DRenderer.js';

const box = document.getElementById('demo');
const scanButton = document.getElementById('demo-scan');
const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
const dark = window.matchMedia('(prefers-color-scheme: dark)').matches;

// The iPad screen's own pieces, laid over the 3D view.
function piece(cls, html = '') {
  const el = document.createElement('div');
  el.className = cls;
  el.innerHTML = html;
  el.hidden = true;
  box.appendChild(el);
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

  // Samplers like the ones in the recording: an AerosolSense on a table, an Apollo on a tripod in the open, both away
  // from the walls and vents.
  const samplers = [];
  const table = furniture.find((f) => f.kind === 'table');
  if (table) samplers.push({ kind: 'AerosolSense', x: table.x + rnd(-0.3, 0.3), z: table.z, base: table.h, tripod: false });
  for (let tries = 0; samplers.length < 2 && tries < 400; tries++) {
    const x = rnd(-W / 2 + 1.2, W / 2 - 1.2), z = rnd(-L / 2 + 1.2, L / 2 - 1.2);
    const clear = vents.every((v) => Math.hypot(v.x - x, v.z - z) > 1.2)
      && samplers.every((s) => Math.hypot(s.x - x, s.z - z) > 1.8)
      && furniture.every((f) => Math.abs(f.x - x) > f.w / 2 + 0.4 || Math.abs(f.z - z) > f.d / 2 + 0.4);
    if (clear) samplers.push({ kind: 'Apollo', x, z, base: 1.05, tripod: true });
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
box.appendChild(renderer.domElement);
const labels = new CSS2DRenderer();
labels.domElement.className = 'demo-labels';
box.appendChild(labels.domElement);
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
controls.minDistance = 4;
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

let room, cloud, model, walls = [], liveEdges = [], minis = [], ventParts = [], samplerParts = [], roomLabels = [];

function disposeTree(root) {
  root.traverse((o) => { if (o.geometry) o.geometry.dispose(); if (o.material) o.material.dispose(); if (o.element) o.element.remove(); });
}
function clear() {
  if (cloud) { scene.remove(cloud); cloud.geometry.dispose(); }
  if (model) { disposeTree(model); scene.remove(model); }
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

// The two sampler types from the recording, each with its own air intake (SamplerCatalog in the app).
const AIM = {
  AerosolSense: 'Aim at the white stack on top. That is the air intake.',
  Apollo: 'Aim at the grille on the side with the logo, not the one above the power jack. That’s the air intake.',
};
function samplerModel(kind) {
  const g = new THREE.Group();
  const mat = (color) => new THREE.MeshStandardMaterial({ color, roughness: 0.55, transparent: true });
  let intake;
  if (kind === 'AerosolSense') {
    const body = new THREE.Mesh(new THREE.BoxGeometry(0.24, 0.26, 0.24), mat(0x8d939b));
    body.position.y = 0.13;
    const stack = new THREE.Mesh(new THREE.CylinderGeometry(0.055, 0.065, 0.12, 24), mat(0xffffff));
    stack.position.y = 0.32;
    g.add(body, stack);
    intake = new THREE.Vector3(0, 0.39, 0);
  } else {
    const body = new THREE.Mesh(new THREE.BoxGeometry(0.26, 0.26, 0.22), mat(0xf2f2f0));
    body.position.y = 0.13;
    const grille = new THREE.Mesh(new THREE.CylinderGeometry(0.085, 0.085, 0.02, 32), mat(0x1d1f22));
    grille.rotation.x = Math.PI / 2;
    grille.position.set(0, 0.13, 0.112);
    g.add(body, grille);
    intake = new THREE.Vector3(0, 0.13, 0.125);
  }
  const glow = new THREE.Mesh(new THREE.SphereGeometry(0.03, 16, 12), new THREE.MeshBasicMaterial({ color: 0x3fd0c8, transparent: true }));
  glow.position.copy(intake);
  g.add(glow);
  g.userData = { glow, intake };
  return g;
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
    // RoomPlan's white lines along the wall while you scan.
    const line = new THREE.LineSegments(new THREE.EdgesGeometry(new THREE.BoxGeometry(...p.size.map((v) => Math.max(v, 0.001)))),
      new THREE.LineBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.9 }));
    line.position.set(...p.at);
    line.visible = false;
    scene.add(line);
    liveEdges.push({ line, at });
  }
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
    const g = samplerModel(s.kind);
    // The intake faces the way it's aimed from: toward the middle of the room.
    const toMiddle = new THREE.Vector3(-s.x, 0, -s.z).normalize();
    g.rotation.y = Math.atan2(toMiddle.x, toMiddle.z);
    g.position.set(s.x, s.base, s.z);
    if (s.tripod) {
      for (let k = 0; k < 3; k++) {
        const a = (k / 3) * Math.PI * 2;
        const leg = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.012, s.base * 1.05, 6), new THREE.MeshStandardMaterial({ color: 0x55585e, transparent: true }));
        leg.position.set(Math.sin(a) * 0.12, -s.base / 2, Math.cos(a) * 0.12);
        leg.rotation.set(Math.cos(a) * 0.12, 0, -Math.sin(a) * 0.12);
        g.add(leg);
      }
    }
    model.add(g);
    const intakeWorld = g.userData.intake.clone().applyAxisAngle(new THREE.Vector3(0, 1, 0), g.rotation.y).add(g.position);
    const tag = label(model, `${s.name}`, 'sampler', s.x, s.base + 0.6, s.z);
    samplerParts.push({ g, tag, s, intakeWorld, facing: toMiddle });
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
}

// ---------- The story ----------
const T = { start: 1.2, scan: 11, processing: 1.4, scanned: 2.2, build: 2.2, perVent: 0.45, travel: 1.4, aim: 1.9, saved: 1.1 };
const ease = (x) => (x < 0.5 ? 2 * x * x : 1 - Math.pow(-2 * x + 2, 2) / 2);
let state = 'idle', t0 = 0, placing = 0;
const from = new THREE.Vector3(), fromTarget = new THREE.Vector3(), to = new THREE.Vector3(), toTarget = new THREE.Vector3(0, 0.9, 0), overviewAt = new THREE.Vector3();

function frameRoom() {
  const size = Math.max(room.W, room.L);
  overviewAt.set(size * 0.68, size * 0.66, size * 0.82).multiplyScalar(Math.min(1.7, Math.max(1, 1.5 / camera.aspect)));
  miniCam.position.set(size * 1.25, size * 1.45, size * 1.65);
  miniCam.lookAt(0, 0, 0);
}

function newRoom() {
  clear();
  room = makeRoom();
  cloud = makeCloud(room);
  scene.add(cloud);
  buildRoom(room);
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
  setModel(1);
  liveEdges.forEach((e) => { e.line.visible = false; });
  ventParts.forEach((p) => { p.mesh.visible = true; p.mesh.material.opacity = 1; p.outline.visible = true; p.fill.visible = false; show(p.check, false); show(p.name, true); });
  samplerParts.forEach((p) => { p.g.visible = true; p.g.traverse((o) => { if (o.material) o.material.opacity = 1; }); p.g.userData.glow.visible = true; p.g.userData.glow.scale.setScalar(1); show(p.tag, true); });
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
  const back = p.s.kind === 'AerosolSense' ? 0.7 : 0.8;
  const pos = p.intakeWorld.clone().addScaledVector(p.facing, back);
  pos.y = p.intakeWorld.y + (p.s.kind === 'AerosolSense' ? 0.45 : 0.12);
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
      samplerParts.forEach((p) => { p.g.visible = true; p.g.traverse((o) => { if (o.material) o.material.opacity = 1; }); p.g.userData.glow.visible = false; });
      if (samplerParts.length) { const pose = aimPose(samplerParts[0]); go(pose.pos, pose.target); }
    }
  } else if (state === 'travel') {
    tween(ease(Math.min(1, t / T.travel)));
    if (t >= T.travel) { state = 'aim'; t0 = now; ui.reticle.hidden = false; say(ui.panel, AIM[samplerParts[placing].s.kind]); }
  } else if (state === 'aim') {
    // The panel stays up long enough to read; then Place Sampler.
    if (t >= T.aim + AIM[samplerParts[placing].s.kind].length * 0.012) {
      ui.panel.querySelector('.primary').classList.add('pressed');
      state = 'saved'; t0 = now;
      const p = samplerParts[placing];
      p.g.userData.glow.visible = true;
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
      else { state = 'back'; go(overviewAt, new THREE.Vector3(0, 0.9, 0)); say(ui.top); }
    }
  } else if (state === 'back') {
    tween(ease(Math.min(1, t / T.travel)));
    if (t >= T.travel) finish();
  } else if (state === 'done') {
    const pulse = 0.5 + 0.5 * Math.sin(now * 3);
    samplerParts.forEach((s) => { s.g.userData.glow.material.opacity = 0.4 + 0.6 * pulse; });
  }
  // Walls between the camera and the room fade, so you can always see inside.
  if (model && model.visible && !['start', 'scan', 'processing', 'scanned'].includes(state)) {
    const view = camera.position.clone().setY(0).normalize();
    const amount = state === 'build' ? ease(Math.min(1, t / T.build)) : 1;
    walls.forEach((w) => { w.mesh.material.opacity = (view.dot(w.out) > 0.35 ? 0.05 : 1) * amount; });
  }
  controls.update();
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
