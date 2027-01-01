import * as THREE from 'three';
import { STLLoader } from 'three/examples/jsm/loaders/STLLoader.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import type { MaterialPreset, StlPartMetrics, UnitType, UpAxis } from '../types/stl';

export const CAD_PALETTE = [
  '#38bdf8', // Sky Cyan
  '#94a3b8', // Brushed Steel
  '#22d3ee', // Aqua
  '#fbbf24', // Amber
  '#34d399', // Emerald
  '#fb7185', // Coral
  '#a78bfa', // Violet
  '#f97316', // Safety Orange
  '#60a5fa', // Cobalt Blue
  '#2dd4bf', // Teal
  '#e879f9', // Magenta
  '#a3e635', // Lime
  '#facc15', // Gold
  '#cbd5e1', // Titanium
];

const stlLoader = new STLLoader();

export function getPaletteColor(index: number): string {
  return CAD_PALETTE[index % CAD_PALETTE.length];
}

export function parseStlBuffer(buffer: ArrayBuffer): {
  geometry: THREE.BufferGeometry;
  metrics: StlPartMetrics;
} {
  const geometry = stlLoader.parse(buffer);
  const posAttr = geometry.getAttribute('position');

  if (!posAttr || posAttr.count === 0) {
    throw new Error('STL file contains no triangle geometry.');
  }

  if (!geometry.getAttribute('normal')) {
    geometry.computeVertexNormals();
  }

  geometry.computeBoundingBox();
  geometry.computeBoundingSphere();

  const metrics = computeGeometryMetrics(geometry);
  return { geometry, metrics };
}

export function computeGeometryMetrics(geometry: THREE.BufferGeometry): StlPartMetrics {
  const posAttr = geometry.getAttribute('position');
  const indexAttr = geometry.getIndex();

  if (!geometry.boundingBox) {
    geometry.computeBoundingBox();
  }
  const box = geometry.boundingBox ?? new THREE.Box3();
  const size = new THREE.Vector3();
  const center = new THREE.Vector3();
  box.getSize(size);
  box.getCenter(center);

  const pA = new THREE.Vector3();
  const pB = new THREE.Vector3();
  const pC = new THREE.Vector3();
  const cb = new THREE.Vector3();
  const ab = new THREE.Vector3();
  const cross = new THREE.Vector3();

  let surfaceArea = 0;
  let signedVolume = 0;

  const triCount = indexAttr ? Math.floor(indexAttr.count / 3) : Math.floor(posAttr.count / 3);

  for (let i = 0; i < triCount; i++) {
    const i0 = indexAttr ? indexAttr.getX(i * 3) : i * 3;
    const i1 = indexAttr ? indexAttr.getX(i * 3 + 1) : i * 3 + 1;
    const i2 = indexAttr ? indexAttr.getX(i * 3 + 2) : i * 3 + 2;

    pA.fromBufferAttribute(posAttr, i0);
    pB.fromBufferAttribute(posAttr, i1);
    pC.fromBufferAttribute(posAttr, i2);

    cb.subVectors(pC, pB);
    ab.subVectors(pA, pB);
    cross.crossVectors(cb, ab);
    surfaceArea += 0.5 * cross.length();

    // Signed tetrahedron volume relative to origin
    cross.crossVectors(pB, pC);
    signedVolume += pA.dot(cross) / 6.0;
  }

  return {
    triangleCount: triCount,
    vertexCount: posAttr.count,
    dimensions: { x: size.x, y: size.y, z: size.z },
    center: { x: center.x, y: center.y, z: center.z },
    min: { x: box.min.x, y: box.min.y, z: box.min.z },
    max: { x: box.max.x, y: box.max.y, z: box.max.z },
    surfaceArea,
    volume: Math.abs(signedVolume),
  };
}

export function createPartMaterial(
  color: string,
  preset: MaterialPreset,
  opacity: number,
  options?: {
    wireframe?: boolean;
    xray?: boolean;
    clippingPlanes?: THREE.Plane[];
  }
): THREE.MeshPhysicalMaterial {
  const isXray = Boolean(options?.xray);
  const isTranslucent = preset === 'translucent' || opacity < 0.99 || isXray;
  const effectiveOpacity = isXray ? Math.min(opacity, 0.34) : opacity;

  let metalness = 0.14;
  let roughness = 0.36;
  let clearcoat = 0.25;
  let clearcoatRoughness = 0.25;

  if (preset === 'matte') {
    metalness = 0.04;
    roughness = 0.78;
    clearcoat = 0.0;
  } else if (preset === 'metallic') {
    metalness = 0.82;
    roughness = 0.24;
    clearcoat = 0.45;
  } else if (preset === 'translucent') {
    metalness = 0.05;
    roughness = 0.14;
    clearcoat = 0.8;
  }

  return new THREE.MeshPhysicalMaterial({
    color: new THREE.Color(color),
    metalness,
    roughness,
    clearcoat,
    clearcoatRoughness,
    transparent: isTranslucent,
    opacity: effectiveOpacity,
    depthWrite: !isXray && effectiveOpacity >= 0.98,
    wireframe: Boolean(options?.wireframe),
    side: THREE.DoubleSide,
    clippingPlanes: options?.clippingPlanes ?? [],
    clipShadows: true,
  });
}

// Shared offscreen renderer so Grid View thumbnails never exhaust browser WebGL contexts.
let thumbRenderer: THREE.WebGLRenderer | null = null;
let thumbEnvRT: THREE.WebGLRenderTarget | null = null;

function getThumbRenderer(): { renderer: THREE.WebGLRenderer; envMap: THREE.Texture } {
  if (!thumbRenderer) {
    thumbRenderer = new THREE.WebGLRenderer({
      antialias: true,
      alpha: true,
      preserveDrawingBuffer: true,
    });
    thumbRenderer.setSize(320, 240);
    thumbRenderer.setPixelRatio(1);
    thumbRenderer.toneMapping = THREE.ACESFilmicToneMapping;
    thumbRenderer.toneMappingExposure = 1.1;

    const pmrem = new THREE.PMREMGenerator(thumbRenderer);
    const roomEnv = new RoomEnvironment();
    thumbEnvRT = pmrem.fromScene(roomEnv, 0.04);
    roomEnv.dispose();
    pmrem.dispose();
  }
  return {
    renderer: thumbRenderer,
    envMap: thumbEnvRT!.texture,
  };
}

export function renderPartThumbnail(
  geometry: THREE.BufferGeometry,
  color: string,
  upAxis: UpAxis,
  preset: MaterialPreset = 'satin'
): string {
  try {
    const { renderer, envMap } = getThumbRenderer();
    const scene = new THREE.Scene();
    scene.environment = envMap;

    const keyLight = new THREE.DirectionalLight(0xffffff, 1.4);
    keyLight.position.set(2, 3, 2.5);
    scene.add(keyLight);

    const rimLight = new THREE.DirectionalLight(0x93c5fd, 0.75);
    rimLight.position.set(-2.5, -1, -2);
    scene.add(rimLight);

    scene.add(new THREE.AmbientLight(0xffffff, 0.35));

    const material = createPartMaterial(color, preset, 1.0);
    const mesh = new THREE.Mesh(geometry, material);

    const container = new THREE.Group();
    if (upAxis === 'z') {
      mesh.rotation.x = -Math.PI / 2;
    }
    container.add(mesh);
    scene.add(container);

    container.updateMatrixWorld(true);
    const box = new THREE.Box3().setFromObject(container);
    const center = new THREE.Vector3();
    const size = new THREE.Vector3();
    box.getCenter(center);
    box.getSize(size);

    container.position.sub(center);

    const maxDim = Math.max(size.x, size.y, size.z, 1e-3);
    const camera = new THREE.PerspectiveCamera(36, 320 / 240, maxDim * 0.01, maxDim * 50);
    const dist = maxDim * 1.95;
    camera.position.set(dist * 0.78, dist * 0.56, dist * 0.85);
    camera.lookAt(0, 0, 0);

    renderer.render(scene, camera);
    const dataUrl = renderer.domElement.toDataURL('image/png');

    material.dispose();
    scene.clear();
    return dataUrl;
  } catch {
    return '';
  }
}

export function formatBytes(bytes: number): string {
  if (bytes === 0) return '0 B';
  const k = 1024;
  const sizes = ['B', 'KB', 'MB', 'GB'];
  const i = Math.min(Math.floor(Math.log(bytes) / Math.log(k)), sizes.length - 1);
  return `${(bytes / Math.pow(k, i)).toFixed(i === 0 ? 0 : 1)} ${sizes[i]}`;
}

export function formatNumber(n: number): string {
  return n.toLocaleString('en-US');
}

export function unitScale(unit: UnitType): number {
  if (unit === 'cm') return 0.1;
  if (unit === 'in') return 1 / 25.4;
  return 1;
}

export function formatLength(mm: number, unit: UnitType): string {
  const scaled = mm * unitScale(unit);
  return `${scaled.toFixed(unit === 'mm' ? 1 : 2)} ${unit}`;
}

export function formatArea(mm2: number, unit: UnitType): string {
  const s = unitScale(unit);
  const scaled = mm2 * s * s;
  return `${scaled >= 1000 ? scaled.toFixed(0) : scaled.toFixed(2)} ${unit}²`;
}

export function formatVolume(mm3: number, unit: UnitType): string {
  const s = unitScale(unit);
  const scaled = mm3 * s * s * s;
  return `${scaled >= 1000 ? scaled.toFixed(0) : scaled.toFixed(2)} ${unit}³`;
}
