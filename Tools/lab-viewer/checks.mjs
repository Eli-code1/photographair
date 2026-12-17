// Checks of the lab viewer's own code on damaged room files, without a browser: node Tools/lab-viewer/checks.mjs
// Each check takes the viewer's functions out of index.html as they are, so it tests the page itself.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import vm from "node:vm";
import assert from "node:assert/strict";

const page = readFileSync(fileURLToPath(new URL("index.html", import.meta.url)), "utf8").split("\n");

// A top-level declaration of the viewer's script: from its first line to the line that closes it at the left edge.
function grab(name) {
  const start = page.findIndex(line => new RegExp(`^(async function|function|const|class) ${name}\\b`).test(line));
  if (start < 0) throw new Error(`index.html has no ${name}`);
  const opens = (page[start].match(/[{[]/g) || []).length, closes = (page[start].match(/[}\]]/g) || []).length;
  if (opens === closes) return page[start];
  const end = page.findIndex((line, index) => index > start && /^}/.test(line));
  return page.slice(start, end + 1).join("\n");
}

const corners = grab("CORNERS") + "\n" + page[page.findIndex(line => line.startsWith("for (const x of [-0.5, 0.5])"))];
const code = [
  "num", "sub", "add", "mulv", "dot", "cross", "norm", "matrixOf", "parseDate", "M", "MIN_WALL", "VENT_COLOURS", "RULES",
  "joined", "MAX_SESSION_MINUTES", "sessionMinutes", "buildScene", "View3D", "VENT_NAMES", "PATTERNS", "AIR", "metres",
  "where", "positionOf", "factsOf",
].map(grab).join("\n") + "\n" + corners + "\nthis.out = { buildScene, sessionMinutes, View3D, factsOf };";
const context = { Image: class { set src(url) { this.url = url; context.images.push(this); } }, images: [] };
vm.createContext(context);
vm.runInContext(code, context);
const { buildScene, sessionMinutes, View3D, factsOf } = context.out;

const placed = (x, y, z) => [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1];
let failed = 0, total = 0;
function check(name, body) {
  total += 1;
  try {
    body();
    console.log(`passed: ${name}`);
  } catch (error) {
    failed += 1;
    console.log(`FAILED: ${name}\n  ${error.message}`);
  }
}

check("a wall without its size or place still draws the room", () => {
  const geometry = { surfaces: [
    { kind: "wall", transform: placed(0, 1.25, -2), dimensions: { x: 4, y: 2.5, z: 0 } },
    { kind: "wall", transform: placed(2, 1.25, 0) },
    { kind: "wall", dimensions: { x: 3, y: 2.5 } },
  ] };
  const scene = buildScene(geometry, {});
  assert.equal(scene.parts.filter(part => part.kind === "wall").length, 1);
  assert.equal(scene.floorY, 0);
});

check("a picture that comes in after it was let go frees its texture", () => {
  const made = [], freed = [];
  const view = Object.create(View3D.prototype);
  view.gl = {
    TEXTURE_2D: 1, RGB: 2, UNSIGNED_BYTE: 3, UNPACK_FLIP_Y_WEBGL: 4,
    createTexture() { const texture = { id: made.length }; made.push(texture); return texture; },
    deleteTexture(texture) { freed.push(texture); },
    bindTexture() {}, pixelStorei() {}, texImage2D() {}, texParameteri() {},
  };
  view.textures = new Map();
  view.draw = () => {};
  for (let index = 0; index < 30; index += 1) view.texture(`picture-${index}.jpg`);
  for (const image of context.images) image.onload();
  const kept = [...view.textures.values()].map(entry => entry.tex);
  assert.equal(kept.length, 24);
  assert.equal(made.length - freed.length, kept.length, "every texture made is kept or freed");
});

check("a session whose stop is years away is cut to 60 days of minutes", () => {
  const minutes = sessionMinutes({ id: "s", startedAt: "2026-01-01T00:00:00Z", stoppedAt: "9999-01-01T00:00:00Z", sensorID: "a" }, []);
  assert.equal(minutes.minutes.length, 60 * 24 * 60);
});

// The app's own annotations.json keeps only each vent's and sampler's transform (the export adds a position).
check("a vent and a sampler with only a transform say their height above the floor", () => {
  const geometry = { surfaces: [{ kind: "floor", transform: placed(0, -0.1, 0), dimensions: { x: 4, y: 3, z: 0 } }] };
  const annotations = {
    hvac: [{ id: "v", type: "supply", transform: placed(1, 2.4, 0), surfaceNormal: { x: 0, y: -1, z: 0 }, widthMeters: 0.3, heightMeters: 0.3 }],
    samplers: [{ id: "s", samplerID: "S1", transform: placed(0, 1.1, 0) }],
  };
  const scene = buildScene(geometry, annotations);
  const height = type => new Map(factsOf(scene.picks.find(pick => pick.type === type), scene).rows).get("Height above the floor");
  assert.equal(height("vent"), "2.50 m");
  assert.equal(height("sampler"), "1.20 m");
});

if (failed) {
  console.log(`${failed} of ${total} checks failed`);
  process.exit(1);
}
console.log(`all ${total} checks passed`);
