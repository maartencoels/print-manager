import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { STLLoader } from 'three/addons/loaders/STLLoader.js';

// Z-up, as in slicers and CAD.
THREE.Object3D.DEFAULT_UP.set(0, 0, 1);

const msg = document.getElementById('msg');

// Key presses inside the WebView never reach the app, so forward the
// viewer's navigation keys over the PrintBrowserKeys channel (absent when
// the page is opened in a normal browser).
const FORWARDED_KEYS = new Set(['Escape', 'ArrowLeft', 'ArrowRight']);
window.addEventListener('keydown', (e) => {
  if (!FORWARDED_KEYS.has(e.key) || e.metaKey || e.ctrlKey || e.altKey) return;
  if (!window.PrintBrowserKeys) return;
  e.preventDefault();
  window.PrintBrowserKeys.postMessage(e.key);
});
function showError(text) {
  msg.textContent = text;
  msg.className = 'error';
}

async function main() {
  const fileUrl = new URLSearchParams(location.search).get('file');
  if (!fileUrl) throw new Error('No file given');
  // Choose the loader by the extension of the file's own `path` query
  // parameter; the URL path is always just ".../file".
  const target = new URL(fileUrl);
  const name = (target.searchParams.get('path') || target.pathname).toLowerCase();

  const res = await fetch(fileUrl);
  if (!res.ok) {
    // The server explains some failures (e.g. OpenSCAD missing) in plain text.
    const type = res.headers.get('content-type') || '';
    const reason = type.startsWith('text/plain') ? (await res.text()).trim() : '';
    throw new Error(reason || 'Could not load file (HTTP ' + res.status + ')');
  }
  const buffer = await res.arrayBuffer();

  let object;
  // 3MF and scad files arrive already converted to STL by the /mesh and /scad routes.
  if (name.endsWith('.stl') || name.endsWith('.3mf') || name.endsWith('.scad')) {
    const geometry = new STLLoader().parse(buffer);
    geometry.computeVertexNormals();
    object = new THREE.Mesh(geometry,
      new THREE.MeshStandardMaterial({ color: 0x8a9db5, roughness: 0.6, metalness: 0.1 }));
  } else {
    throw new Error('Unsupported file type');
  }

  // Z-up scene (camera.up is set below).
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0xf0f0f0);
  scene.add(object);
  scene.add(new THREE.HemisphereLight(0xffffff, 0x666677, 1.2));
  const sun = new THREE.DirectionalLight(0xffffff, 1.5);
  sun.position.set(1, -1, 2);
  scene.add(sun);

  const box = new THREE.Box3().setFromObject(object);
  if (box.isEmpty()) throw new Error('Model is empty');
  const center = box.getCenter(new THREE.Vector3());
  const size = box.getSize(new THREE.Vector3()).length() || 1;

  const camera = new THREE.PerspectiveCamera(45, 1, size / 100, size * 100);
  camera.up.set(0, 0, 1);
  camera.position.copy(center).add(new THREE.Vector3(1, -1.4, 0.9).multiplyScalar(size * 0.9));
  camera.lookAt(center);

  const renderer = new THREE.WebGLRenderer({ antialias: true });
  renderer.setPixelRatio(window.devicePixelRatio);
  document.body.appendChild(renderer.domElement);

  const controls = new OrbitControls(camera, renderer.domElement);
  controls.target.copy(center);
  controls.update();

  function resize() {
    const w = window.innerWidth, h = window.innerHeight;
    renderer.setSize(w, h);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
  }
  window.addEventListener('resize', resize);
  resize();
  msg.textContent = '';

  renderer.setAnimationLoop(() => renderer.render(scene, camera));
}

main().catch((e) => showError(String(e && e.message ? e.message : e)));
