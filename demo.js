// The demo classroom from the app (Packages/IndoorAirMapperCore/.../Fixtures/DemoClassroom*.swift), drawn with three.js.
// "Scan the Room" turns the camera around the room the way you would with the iPad while a point cloud fills in, then
// the room becomes the model the app shows in Review in 3D. Metres, floor at y = 0, centered like the app's world.
import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { CSS2DRenderer, CSS2DObject } from 'three/addons/renderers/CSS2DRenderer.js';

const box = document.getElementById('demo');
const hud = document.getElementById('demo-hud');
const bar = document.getElementById('demo-bar');
const scanButton = document.getElementById('demo-scan');
const airButton = document.getElementById('demo-air');
const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

// The room, from DemoClassroom+Geometry.swift and +Annotations.swift.
const W = 8, L = 6, H = 3;
const door = { x: 0, z: -3, w: 0.9, h: 2.1 };
const win = { x: 4, z: 1.0, y: 1.6, w: 1.5, h: 1.2 };
const table = { x: 0, y: 0.375, z: 0, w: 1.6, h: 0.75, d: 0.8 };
const storage = { x: -3.5, y: 0.9, z: 2.5, w: 0.9, h: 1.8, d: 0.45 };
const vents = [
  { name: 'Supply', x: -2.5, y: 3.0, z: 0, w: 0.61, h: 0.61, on: 'ceiling' },
  { name: 'Supply', x: 1.5, y: 3.0, z: 1.5, w: 0.61, h: 0.61, on: 'ceiling' },
  { name: 'Return', x: 3.99, y: 2.4, z: -2.0, w: 0.84, h: 0.25, on: 'east' },
];
const samplers = [
  { name: 'AE-104', x: 0.5, y: 1.118, z: 0.1 },
  { name: 'AE-105', x: -2.0, y: 1.2, z: -1.0 },
];

const dark = window.matchMedia('(prefers-color-scheme: dark)').matches;
const scene = new THREE.Scene();
const finalBg = new THREE.Color(dark ? 0x101214 : 0xf3f4f6), scanBg = new THREE.Color(0x0c0e11);
scene.background = scanBg.clone();

const camera = new THREE.PerspectiveCamera(55, 1, 0.05, 100);
const renderer = new THREE.WebGLRenderer({ antialias: true });
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
box.appendChild(renderer.domElement);
const labels = new CSS2DRenderer();
labels.domElement.className = 'demo-labels';
box.appendChild(labels.domElement);

scene.add(new THREE.HemisphereLight(0xffffff, 0x9aa0a8, 2.3));
const sun = new THREE.DirectionalLight(0xffffff, 1.0);
sun.position.set(5, 9, 4);
scene.add(sun);

const controls = new OrbitControls(camera, labels.domElement);
controls.target.set(0, 1, 0);
controls.enableDamping = true;
controls.maxPolarAngle = Math.PI * 0.49;
controls.minDistance = 4;
controls.maxDistance = 22;
controls.enabled = false;

// ---------- The point cloud the "scan" collects ----------
function samplePoints() {
  const pts = [], cols = [];
  const add = (x, y, z) => { pts.push(x, y, z); };
  const rnd = (a, b) => a + Math.random() * (b - a);
  // Floor.
  for (let i = 0; i < 14000; i++) add(rnd(-W / 2, W / 2), 0, rnd(-L / 2, L / 2));
  // Walls, leaving the door and window open.
  const wall = (n, f) => { for (let i = 0; i < n; i++) { const p = f(); if (p) add(...p); } };
  wall(8000, () => { const x = rnd(-W / 2, W / 2), y = rnd(0, H); return (Math.abs(x - door.x) < door.w / 2 && y < door.h) ? null : [x, y, -L / 2]; });
  wall(8000, () => [rnd(-W / 2, W / 2), rnd(0, H), L / 2]);
  wall(6000, () => [-W / 2, rnd(0, H), rnd(-L / 2, L / 2)]);
  wall(6000, () => { const z = rnd(-L / 2, L / 2), y = rnd(0, H); return (Math.abs(z - win.z) < win.w / 2 && Math.abs(y - win.y) < win.h / 2) ? null : [W / 2, y, z]; });
  // The table and the cabinet: their tops and sides.
  const block = (b, n) => {
    for (let i = 0; i < n; i++) {
      const face = Math.floor(Math.random() * 5);
      const u = rnd(-0.5, 0.5), v = rnd(-0.5, 0.5);
      if (face === 0) add(b.x + u * b.w, b.y + b.h / 2, b.z + v * b.d);
      else if (face === 1) add(b.x + u * b.w, b.y + v * b.h, b.z + b.d / 2);
      else if (face === 2) add(b.x + u * b.w, b.y + v * b.h, b.z - b.d / 2);
      else if (face === 3) add(b.x + b.w / 2, b.y + v * b.h, b.z + u * b.d);
      else add(b.x - b.w / 2, b.y + v * b.h, b.z + u * b.d);
    }
  };
  block(table, 2500);
  block(storage, 2000);
  // Vent grilles show up as denser patches.
  for (const v of vents) for (let i = 0; i < 300; i++) {
    if (v.on === 'ceiling') add(v.x + rnd(-v.w / 2, v.w / 2), v.y - 0.01, v.z + rnd(-v.h / 2, v.h / 2));
    else add(v.x, v.y + rnd(-v.h / 2, v.h / 2), v.z + rnd(-v.w / 2, v.w / 2));
  }
  const n = pts.length / 3;
  const reveal = new Float32Array(n);
  const c = new THREE.Color();
  for (let i = 0; i < n; i++) {
    const x = pts[i * 3], y = pts[i * 3 + 1], z = pts[i * 3 + 2];
    // The turn starts facing the door (south) and goes round once.
    let a = Math.atan2(x, -z);
    if (a < 0) a += Math.PI * 2;
    reveal[i] = Math.min(1, a / (Math.PI * 2) + Math.random() * 0.03);
    c.setHSL(0.5 + 0.12 * (y / H), 0.8, 0.62);
    cols.push(c.r, c.g, c.b);
  }
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(pts, 3));
  g.setAttribute('color', new THREE.Float32BufferAttribute(cols, 3));
  g.setAttribute('reveal', new THREE.BufferAttribute(reveal, 1));
  return g;
}

const cloudMaterial = new THREE.ShaderMaterial({
  uniforms: { progress: { value: 0 }, fade: { value: 1 }, scale: { value: 1 } },
  vertexColors: true,
  transparent: true,
  depthWrite: false,
  vertexShader: `
    attribute float reveal;
    uniform float progress; uniform float scale;
    varying vec3 vColor; varying float vShow; varying float vFresh;
    void main() {
      vColor = color;
      vShow = step(reveal, progress);
      vFresh = 1.0 - clamp((progress - reveal) * 12.0, 0.0, 1.0);
      vec4 mv = modelViewMatrix * vec4(position, 1.0);
      gl_PointSize = min((1.7 + 3.5 * vFresh) * scale * (5.0 / -mv.z), 6.0 * scale);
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
const cloud = new THREE.Points(samplePoints(), cloudMaterial);
scene.add(cloud);

// ---------- The finished model, like Review in 3D ----------
const model = new THREE.Group();
scene.add(model);
const surface = (color, opacity = 1) => new THREE.MeshStandardMaterial({ color, roughness: 0.9, transparent: true, opacity, side: THREE.DoubleSide });
const edgeColor = dark ? 0x9aa3ad : 0x4a5058;
function solid(w, h, d, color, x, y, z, opacity = 1) {
  const mesh = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), surface(color, opacity));
  mesh.position.set(x, y, z);
  const edges = new THREE.LineSegments(new THREE.EdgesGeometry(mesh.geometry), new THREE.LineBasicMaterial({ color: edgeColor, transparent: true }));
  mesh.add(edges);
  model.add(mesh);
  return mesh;
}
const floor = solid(W, 0.02, L, dark ? 0x2a2e33 : 0xd9dce0, 0, -0.01, 0);
const walls = [
  { mesh: solid(W, H, 0.06, 0xfafafa, 0, H / 2, -L / 2), out: new THREE.Vector3(0, 0, -1) },
  { mesh: solid(W, H, 0.06, 0xfafafa, 0, H / 2, L / 2), out: new THREE.Vector3(0, 0, 1) },
  { mesh: solid(0.06, H, L, 0xfafafa, -W / 2, H / 2, 0), out: new THREE.Vector3(-1, 0, 0) },
  { mesh: solid(0.06, H, L, 0xfafafa, W / 2, H / 2, 0), out: new THREE.Vector3(1, 0, 0) },
];
solid(door.w, door.h, 0.08, 0x8a6a4a, door.x, door.h / 2, door.z);
solid(0.08, win.h, win.w, 0x8fc3e8, win.x, win.y, win.z, 0.7);
solid(table.w, table.h, table.d, 0xb9a58a, table.x, table.y, table.z);
solid(storage.w, storage.h, storage.d, 0xa7adb5, storage.x, storage.y, storage.z);

const ventMeshes = vents.map((v) => {
  const ventColor = v.name === 'Supply' ? 0x2a6fdb : 0xc8323f;
  const geo = v.on === 'ceiling' ? new THREE.BoxGeometry(v.w, 0.03, v.h) : new THREE.BoxGeometry(0.03, v.h, v.w);
  const m = new THREE.Mesh(geo, new THREE.MeshStandardMaterial({ color: ventColor, emissive: ventColor, emissiveIntensity: 0.25, transparent: true }));
  m.position.set(v.x, v.on === 'ceiling' ? v.y - 0.02 : v.y, v.z);
  const outline = new THREE.LineSegments(new THREE.EdgesGeometry(new THREE.BoxGeometry(...(v.on === 'ceiling' ? [v.w + 0.2, 0.05, v.h + 0.2] : [0.05, v.h + 0.2, v.w + 0.2]))),
    new THREE.LineBasicMaterial({ color: 0x3fd0c8, transparent: true }));
  // The detection box lives beside the vent, so it can close in on it while the vent itself fades in.
  outline.position.copy(m.position);
  model.add(outline);
  m.userData.outline = outline;
  model.add(m);
  return m;
});
const samplerMeshes = samplers.map((s) => {
  const g = new THREE.Group();
  const body = new THREE.Mesh(new THREE.CylinderGeometry(0.12, 0.14, 0.36, 24), new THREE.MeshStandardMaterial({ color: 0xe07a2e, roughness: 0.5 }));
  g.add(body);
  const ring = new THREE.Mesh(new THREE.RingGeometry(0.35, 0.42, 48), new THREE.MeshBasicMaterial({ color: 0xe07a2e, transparent: true, opacity: 0.5, side: THREE.DoubleSide }));
  ring.rotation.x = -Math.PI / 2;
  ring.position.y = -s.y + 0.01;
  g.add(ring);
  const standTop = -0.18, standBottom = s.x === 0.5 ? -(s.y - 0.75) : -s.y;
  const stand = new THREE.Mesh(new THREE.CylinderGeometry(0.015, 0.015, standTop - standBottom, 8), new THREE.MeshStandardMaterial({ color: 0x55585e }));
  stand.position.y = (standTop + standBottom) / 2;
  g.add(stand);
  g.position.set(s.x, s.y, s.z);
  model.add(g);
  return g;
});

function label(text, kind, x, y, z) {
  const el = document.createElement('div');
  el.className = 'demo-label ' + kind;
  el.textContent = text;
  const o = new CSS2DObject(el);
  o.position.set(x, y, z);
  model.add(o);
  return el;
}
const ventLabels = vents.map((v) => label(v.name, 'vent', v.on === 'ceiling' ? v.x : v.x - 0.1, v.on === 'ceiling' ? v.y - 0.25 : v.y + 0.3, v.z));
const samplerLabels = samplers.map((s) => label(s.name, 'sampler', s.x, s.y + 0.4, s.z));
const roomLabels = [label('Door', 'plain', door.x, door.h + 0.25, door.z + 0.1), label('Window', 'plain', win.x - 0.1, win.y + win.h / 2 + 0.25, win.z)];
const labelEls = [...ventLabels, ...samplerLabels, ...roomLabels];
const show = (el, on) => { el.style.opacity = on ? 1 : 0; };

// ---------- Airflow: a rough picture, like the app's own drawing ----------
const N = 700;
const flowPos = new Float32Array(N * 3), flowAge = new Float32Array(N);
const flowVel = Array.from({ length: N }, () => new THREE.Vector3());
const returnVent = new THREE.Vector3(vents[2].x, vents[2].y, vents[2].z);
function respawn(i) {
  const v = vents[i % 2];
  flowPos[i * 3] = v.x + (Math.random() - 0.5) * v.w;
  flowPos[i * 3 + 1] = v.y - 0.05;
  flowPos[i * 3 + 2] = v.z + (Math.random() - 0.5) * v.h;
  flowVel[i].set((Math.random() - 0.5) * 0.6, -1.4, (Math.random() - 0.5) * 0.6);
  flowAge[i] = 0;
}
for (let i = 0; i < N; i++) { respawn(i); flowAge[i] = Math.random() * 12; }
const flowGeo = new THREE.BufferGeometry();
flowGeo.setAttribute('position', new THREE.BufferAttribute(flowPos, 3));
const flow = new THREE.Points(flowGeo, new THREE.PointsMaterial({ color: 0x2f7fd8, size: 0.09, transparent: true, opacity: 0.85, depthWrite: false }));
flow.visible = false;
scene.add(flow);
const tmp = new THREE.Vector3();
function stepFlow(dt) {
  for (let i = 0; i < N; i++) {
    const p = tmp.set(flowPos[i * 3], flowPos[i * 3 + 1], flowPos[i * 3 + 2]);
    const v = flowVel[i];
    const toReturn = returnVent.clone().sub(p);
    const dist = toReturn.length();
    v.multiplyScalar(1 - 1.2 * dt).add(toReturn.normalize().multiplyScalar(0.9 * dt));
    v.x += (Math.random() - 0.5) * 0.4 * dt; v.z += (Math.random() - 0.5) * 0.4 * dt;
    p.addScaledVector(v, dt);
    if (p.y < 0.1) { p.y = 0.1; v.y = Math.abs(v.y) * 0.3; }
    p.x = Math.max(-W / 2 + 0.05, Math.min(W / 2 - 0.05, p.x));
    p.z = Math.max(-L / 2 + 0.05, Math.min(L / 2 - 0.05, p.z));
    flowPos[i * 3] = p.x; flowPos[i * 3 + 1] = p.y; flowPos[i * 3 + 2] = p.z;
    flowAge[i] += dt;
    if (dist < 0.35 || flowAge[i] > 14) respawn(i);
  }
  flowGeo.attributes.position.needsUpdate = true;
}

// ---------- The story ----------
let state = 'idle', t0 = 0;
const SCAN = 8, BUILD = 2.2;
function setModel(amount) {
  model.visible = amount > 0;
  model.traverse((o) => {
    if (o.material && o.material.userData.base === undefined) o.material.userData.base = o.material.opacity;
    if (o.material) o.material.opacity = o.material.userData.base * amount;
  });
  roomLabels.forEach((el) => show(el, amount > 0.9));
  ventMeshes.forEach((m) => { m.visible = false; m.userData.outline.visible = false; });
  samplerMeshes.forEach((g) => { g.visible = false; });
  ventLabels.forEach((el) => show(el, false));
  samplerLabels.forEach((el) => show(el, false));
}
// Finding vents: a box closes in on each vent in turn, then the vent and its label appear; the samplers come last.
const VENTS = 3.6;
function findVents(t) {
  vents.forEach((v, i) => {
    const m = ventMeshes[i], o = m.userData.outline;
    const k = Math.max(0, Math.min(1, (t - 0.4 - i * 0.9) / 0.7));
    o.visible = k > 0;
    o.scale.setScalar(1 + 1.6 * (1 - ease(k)));
    o.material.opacity = k;
    m.visible = k >= 1;
    if (m.visible) m.material.opacity = Math.min(1, (t - 1.1 - i * 0.9) / 0.4);
    show(ventLabels[i], k >= 1);
  });
  const s = t > VENTS - 0.6;
  samplerMeshes.forEach((g) => { g.visible = s; });
  samplerLabels.forEach((el) => show(el, s));
}
function overview() {
  camera.position.copy(to);
  controls.target.set(0, 0.9, 0);
}
function idle() {
  state = 'idle';
  cloudMaterial.uniforms.progress.value = 0;
  cloudMaterial.uniforms.fade.value = 1;
  setModel(0);
  scene.background.copy(scanBg);
  flow.visible = false;
  airButton.disabled = true;
  airButton.textContent = 'Show Airflow';
  controls.enabled = false;
  camera.position.set(0, 1.5, 0.6);
  controls.target.set(0, 1.35, -3);
  hud.hidden = false;
  box.classList.remove('scanning');
  hud.querySelector('span').textContent = 'Ready to scan';
  bar.style.width = '0%';
  scanButton.textContent = 'Scan the Room';
}
function finished() {
  state = 'done';
  cloudMaterial.uniforms.fade.value = 0.12;
  setModel(1);
  findVents(99);
  scene.background.copy(finalBg);
  box.classList.remove('scanning');
  hud.hidden = true;
  controls.enabled = true;
  airButton.disabled = false;
  scanButton.textContent = 'Scan Again';
  overview();
}
scanButton.addEventListener('click', () => {
  if (reduceMotion) { cloudMaterial.uniforms.progress.value = 1; finished(); return; }
  idle();
  state = 'scan';
  box.classList.add('scanning');
  t0 = performance.now() / 1000;
  hud.querySelector('span').textContent = 'Scanning';
});
airButton.addEventListener('click', () => {
  flow.visible = !flow.visible;
  airButton.textContent = flow.visible ? 'Hide Airflow' : 'Show Airflow';
});

const ease = (x) => x < 0.5 ? 2 * x * x : 1 - Math.pow(-2 * x + 2, 2) / 2;
const from = new THREE.Vector3(), to = new THREE.Vector3(5.4, 5.3, 6.5), toWide = to.clone();
function frame() {
  const now = performance.now() / 1000;
  if (state === 'scan') {
    const p = Math.min(1, (now - t0) / SCAN);
    cloudMaterial.uniforms.progress.value = p;
    // Turning in place with the iPad, starting at the door.
    const a = p * Math.PI * 2;
    camera.position.set(Math.sin(a) * -0.4, 1.5 + Math.sin(a * 3) * 0.04, Math.cos(a) * 0.4);
    controls.target.set(Math.sin(a) * 4, 1.3, -Math.cos(a) * 4);
    bar.style.width = Math.round(p * 100) + '%';
    if (p >= 1) { state = 'build'; t0 = now; from.copy(camera.position); hud.querySelector('span').textContent = 'Building the model'; }
  } else if (state === 'build') {
    const p = Math.min(1, (now - t0) / BUILD), e = ease(p);
    camera.position.lerpVectors(from, to, e);
    controls.target.set(0, 1.3 - 0.4 * e, -4 * (1 - e));
    cloudMaterial.uniforms.fade.value = 1 - 0.88 * e;
    setModel(e);
    scene.background.copy(scanBg).lerp(finalBg, e);
    if (p >= 1) { state = 'vents'; t0 = now; box.classList.remove('scanning'); hud.querySelector('span').textContent = 'Finding vents'; bar.style.width = '100%'; }
  } else if (state === 'vents') {
    const t = now - t0;
    findVents(t);
    if (t >= VENTS) finished();
  } else if (state === 'done') {
    const pulse = 0.55 + 0.45 * Math.sin(now * 3);
    ventMeshes.forEach((m) => { m.userData.outline.material.opacity = 0.25 + 0.35 * pulse; });
    if (flow.visible) stepFlow(1 / 60);
  }
  // Walls between the camera and the room fade, so you can always see inside.
  if (model.visible && state !== 'scan') {
    const view = camera.position.clone().setY(0).normalize();
    const amount = state === 'build' ? ease(Math.min(1, (now - t0) / BUILD)) : 1;
    walls.forEach((w) => {
      const facing = view.dot(w.out) > 0.35;
      w.mesh.material.opacity = (facing ? 0.05 : 1) * amount;
    });
  }
  controls.update();
  camera.lookAt(controls.target);
  renderer.render(scene, camera);
  labels.render(scene, camera);
  requestAnimationFrame(frame);
}

function resize() {
  const w = box.clientWidth, h = box.clientHeight;
  renderer.setSize(w, h);
  labels.setSize(w, h);
  camera.aspect = w / h;
  // A narrow screen (a phone) needs the camera further back to see the whole room.
  to.copy(toWide).multiplyScalar(Math.min(1.7, Math.max(1, 1.5 / camera.aspect)));
  if (state === 'done') camera.position.copy(to);
  camera.updateProjectionMatrix();
  cloudMaterial.uniforms.scale.value = h / 420;
}
new ResizeObserver(resize).observe(box);
resize();
idle();
requestAnimationFrame(frame);
new IntersectionObserver((entries, seen) => {
  if (entries.some((e) => e.isIntersecting)) { seen.disconnect(); if (state === 'idle') scanButton.click(); }
}, { threshold: 0.5 }).observe(box);
