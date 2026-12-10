// A shop's goods on their shelves in the browser: the model manifest and the pick map, nothing else.
// Each model is loaded once and drawn as one InstancedMesh for all its packs. A model that is missing or fails to
// load is drawn as a box of its size and colour. Click a pack to see what it is.
//
// ?manifest=<url>&pickmap=<url> picks other files (default: the ones the dev server or the build put at shop/).
import * as THREE from "three";
import { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import { boards, bounds, byModel, nameOf, placements } from "./shop.js";

const params = new URLSearchParams(location.search);
const manifestUrl = new URL(params.get("manifest") ?? "shop/manifest.json", location.href);
const pickmapUrl = new URL(params.get("pickmap") ?? "shop/pickmap.json", location.href);
const status = document.getElementById("status");
const info = document.getElementById("info");

const renderer = new THREE.WebGLRenderer({ antialias: true });
renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
renderer.setSize(innerWidth, innerHeight);
renderer.outputColorSpace = THREE.SRGBColorSpace;
renderer.toneMapping = THREE.ACESFilmicToneMapping;
document.body.appendChild(renderer.domElement);

const scene = new THREE.Scene();
scene.background = new THREE.Color("#1b1d22");
scene.add(new THREE.HemisphereLight("#f4f1ea", "#30343c", 2.2));
const sun = new THREE.DirectionalLight("#ffffff", 1.6);
sun.position.set(3, 6, 4);
scene.add(sun);
const camera = new THREE.PerspectiveCamera(60, innerWidth / innerHeight, 0.02, 200);
const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true;

const floor = new THREE.Mesh(new THREE.PlaneGeometry(40, 40), new THREE.MeshStandardMaterial({ color: "#3a3d44", roughness: 0.9 }));
floor.rotation.x = -Math.PI / 2;
scene.add(floor);
scene.add(new THREE.GridHelper(40, 40, "#555a63", "#454950"));

const tmp = new THREE.Object3D();
function matrixOf(base, yaw, lift = 0) {
  tmp.position.set(base[0], base[1] + lift, base[2]);
  tmp.rotation.set(0, yaw, 0);
  tmp.scale.set(1, 1, 1);
  tmp.updateMatrix();
  return tmp.matrix.clone();
}

/** The model's one mesh (the kit's models have one), its geometry in the model's own frame. */
function meshOf(gltf) {
  let mesh = null;
  gltf.scene.updateMatrixWorld(true);
  gltf.scene.traverse((o) => {
    if (!mesh && o.isMesh) mesh = o;
  });
  if (!mesh) return null;
  const geometry = mesh.geometry.clone();
  geometry.applyMatrix4(mesh.matrixWorld);
  return { geometry, material: mesh.material };
}

const picks = []; // instanced mesh -> its placements, for clicking

async function main() {
  const [manifest, pickmap] = await Promise.all([manifestUrl, pickmapUrl].map(async (url) => {
    const res = await fetch(url);
    if (!res.ok) throw new Error(`${url.pathname}: HTTP ${res.status}`);
    return res.json();
  }));
  const entries = new Map(manifest.products.map((m) => [m.id, m]));
  const list = placements(pickmap);
  const groups = byModel(list);
  const loader = new GLTFLoader();
  let asModels = 0, asBoxes = 0;

  await Promise.all([...groups].map(async ([modelId, group]) => {
    const entry = entries.get(modelId);
    let shape = null;
    if (entry) {
      try {
        shape = meshOf(await loader.loadAsync(new URL(entry.file, manifestUrl).href));
      } catch (e) {
        console.warn(`${modelId}: ${e.message}: drawn as a box`);
      }
    }
    let lift = 0;
    if (!shape) {
      // a box of the pack's size, standing on its base, in the manifest's colour
      const [w, h, d] = group[0].size;
      shape = { geometry: new THREE.BoxGeometry(w, h, d), material: new THREE.MeshStandardMaterial({ color: entry?.colour ?? "#c9ccd2", roughness: 0.7 }) };
      lift = h / 2;
      asBoxes += group.length;
    } else asModels += group.length;
    const mesh = new THREE.InstancedMesh(shape.geometry, shape.material, group.length);
    group.forEach((p, i) => mesh.setMatrixAt(i, matrixOf(p.base, p.yaw, lift)));
    mesh.instanceMatrix.needsUpdate = true;
    mesh.computeBoundingSphere();
    scene.add(mesh);
    picks.push({ mesh, group, entry });
  }));

  const shelf = boards(list);
  const boardMesh = new THREE.InstancedMesh(new THREE.BoxGeometry(1, 1, 1), new THREE.MeshStandardMaterial({ color: "#9aa0a8", metalness: 0.4, roughness: 0.5 }), shelf.length);
  shelf.forEach((b, i) => {
    tmp.position.set(...b.centre);
    tmp.rotation.set(0, b.yaw, 0);
    tmp.scale.set(...b.size);
    tmp.updateMatrix();
    boardMesh.setMatrixAt(i, tmp.matrix);
  });
  scene.add(boardMesh);

  const box = bounds(list);
  // From the door, at eye height, looking into the shop.
  controls.target.set(box.centre[0], 0.9, box.centre[2]);
  camera.position.set(box.centre[0] + 0.4, 1.7, box.max[2] + 1.8);
  controls.update();
  status.textContent = `${list.length} packs of ${groups.size} products: ${asModels} as models, ${asBoxes} as boxes. Drag to turn, scroll to zoom, click a pack.`;
  document.body.dataset.ready = "1";
}

const ray = new THREE.Raycaster();
renderer.domElement.addEventListener("click", (event) => {
  const pointer = new THREE.Vector2((event.clientX / innerWidth) * 2 - 1, -(event.clientY / innerHeight) * 2 + 1);
  ray.setFromCamera(pointer, camera);
  const hit = ray.intersectObjects(picks.map((p) => p.mesh), false)[0];
  if (!hit) return void (info.textContent = "");
  const pick = picks.find((p) => p.mesh === hit.object);
  const p = pick.group[hit.instanceId];
  info.textContent = `${nameOf(pick.entry) || p.model} (${p.product})${pick.entry?.age_18 ? " - 18+" : ""}`;
});

addEventListener("resize", () => {
  camera.aspect = innerWidth / innerHeight;
  camera.updateProjectionMatrix();
  renderer.setSize(innerWidth, innerHeight);
});
renderer.setAnimationLoop(() => {
  controls.update();
  renderer.render(scene, camera);
});
main().catch((e) => {
  status.textContent = `Could not load the shop: ${e.message}. See engines/web/README.md.`;
  console.error(e);
});
