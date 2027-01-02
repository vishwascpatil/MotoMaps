import { forwardRef, useEffect, useImperativeHandle, useRef } from 'react';
import * as THREE from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import type {
  BackgroundTheme,
  CameraPreset,
  ClipAxis,
  ShadingMode,
  StlPartItem,
  ViewMode,
} from '../types/stl';
import { createPartMaterial } from '../lib/stlUtils';
import { getMotoMapsPartMeta } from '../lib/motomapsPreset';

export interface MotoMapsViewportHandle {
  applyCameraPreset: (preset: CameraPreset) => void;
}

interface MotoMapsViewportProps {
  parts: StlPartItem[];
  selectedPartId: string | null;
  viewMode: ViewMode;
  shadingMode: ShadingMode;
  explodeAmount: number;
  clipAxis: ClipAxis;
  clipPercent: number;
  backgroundTheme: BackgroundTheme;
  showGrid: boolean;
  showLiveDial: boolean;
  onSelectPart: (id: string) => void;
}

/** Draw crisp MotoMaps white day-mode round navigation dial onto a CanvasTexture. */
function createLiveDialTexture(): THREE.CanvasTexture {
  const size = 512;
  const c = document.createElement('canvas');
  c.width = size;
  c.height = size;
  const ctx = c.getContext('2d')!;

  const cx = size / 2;
  const cy = size / 2;

  ctx.fillStyle = '#080A0E';
  ctx.fillRect(0, 0, size, size);

  ctx.save();
  ctx.beginPath();
  ctx.arc(cx, cy, 248, 0, Math.PI * 2);
  ctx.clip();

  // Crisp pure-white day map
  ctx.fillStyle = '#FFFFFF';
  ctx.fillRect(0, 0, size, size);

  // Straight grey background vector roads
  ctx.lineCap = 'round';
  ctx.strokeStyle = '#ACB4C0';
  ctx.lineWidth = 7;
  for (const [x0, y0, x1, y1] of [
    [0, 320, 512, 265],
    [0, 360, 512, 305],
    [130, 0, 185, 512],
    [350, 0, 415, 512],
    [25, 195, 512, 130],
    [260, 325, 290, 512],
  ]) {
    ctx.beginPath();
    ctx.moveTo(x0, y0);
    ctx.lineTo(x1, y1);
    ctx.stroke();
  }

  // Primary arterial dual-carriageway
  ctx.strokeStyle = '#687280';
  ctx.lineWidth = 10;
  for (const off of [-9, 9]) {
    ctx.beginPath();
    ctx.moveTo(cx + off - 45, 0);
    ctx.lineTo(cx + off + 48, 512);
    ctx.stroke();
  }

  // Active blue route with white Google Maps halo
  ctx.strokeStyle = '#FFFFFF';
  ctx.lineWidth = 28;
  ctx.beginPath();
  ctx.moveTo(cx + 8, 512);
  ctx.lineTo(cx + 4, 292);
  ctx.lineTo(cx + 2, 175);
  ctx.lineTo(cx - 88, 95);
  ctx.stroke();

  ctx.strokeStyle = '#2484FF';
  ctx.lineWidth = 18;
  ctx.beginPath();
  ctx.moveTo(cx + 8, 512);
  ctx.lineTo(cx + 4, 292);
  ctx.lineTo(cx + 2, 175);
  ctx.lineTo(cx - 88, 95);
  ctx.stroke();

  // Crisp white junction turn arrow
  ctx.strokeStyle = '#000000';
  ctx.lineWidth = 14;
  ctx.beginPath();
  ctx.moveTo(cx + 3, 212);
  ctx.lineTo(cx + 2, 175);
  ctx.lineTo(cx - 24, 152);
  ctx.stroke();
  ctx.strokeStyle = '#FFFFFF';
  ctx.lineWidth = 7;
  ctx.beginPath();
  ctx.moveTo(cx + 3, 212);
  ctx.lineTo(cx + 2, 175);
  ctx.lineTo(cx - 24, 152);
  ctx.stroke();

  // Rider navigation puck (symmetric bold black ring + blue chevron)
  const py = 292;
  ctx.fillStyle = '#FFFFFF';
  ctx.beginPath();
  ctx.arc(cx, py, 33, 0, Math.PI * 2);
  ctx.fill();
  ctx.strokeStyle = '#000000';
  ctx.lineWidth = 6.5;
  ctx.beginPath();
  ctx.arc(cx, py, 27, 0, Math.PI * 2);
  ctx.stroke();
  ctx.fillStyle = '#2484FF';
  ctx.beginPath();
  ctx.moveTo(cx, py - 18);
  ctx.lineTo(cx + 15, py + 13);
  ctx.lineTo(cx, py + 5);
  ctx.lineTo(cx - 15, py + 13);
  ctx.closePath();
  ctx.fill();

  // Sleek top turn pill
  ctx.fillStyle = '#FFFFFF';
  ctx.strokeStyle = '#2484FF';
  ctx.lineWidth = 3;
  ctx.beginPath();
  ctx.roundRect(cx - 94, 42, 188, 50, 25);
  ctx.fill();
  ctx.stroke();
  ctx.fillStyle = '#000000';
  ctx.font = 'bold 26px ui-monospace, monospace';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText('↖  250m', cx, 68);

  // Outer bezel progress ring
  ctx.strokeStyle = '#ACB4C0';
  ctx.lineWidth = 10;
  ctx.beginPath();
  ctx.arc(cx, cy, 240, 0, Math.PI * 2);
  ctx.stroke();
  ctx.strokeStyle = '#2484FF';
  ctx.beginPath();
  ctx.arc(cx, cy, 240, -Math.PI / 2, -Math.PI / 2 + Math.PI * 0.85);
  ctx.stroke();

  ctx.restore();

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.needsUpdate = true;
  return tex;
}

export const MotoMapsViewport = forwardRef<MotoMapsViewportHandle, MotoMapsViewportProps>(
  function MotoMapsViewport(
    {
      parts,
      selectedPartId,
      viewMode,
      shadingMode,
      explodeAmount,
      clipAxis,
      clipPercent,
      backgroundTheme,
      showGrid,
      showLiveDial,
      onSelectPart,
    },
    ref
  ) {
    const containerRef = useRef<HTMLDivElement | null>(null);
    const sceneRef = useRef<THREE.Scene | null>(null);
    const cameraRef = useRef<THREE.PerspectiveCamera | null>(null);
    const controlsRef = useRef<OrbitControls | null>(null);
    const rootRef = useRef<THREE.Group | null>(null);
    const gridRef = useRef<THREE.GridHelper | null>(null);
    const rendererRef = useRef<THREE.WebGLRenderer | null>(null);
    const dialMeshRef = useRef<THREE.Mesh | null>(null);
    const onSelectRef = useRef(onSelectPart);
    onSelectRef.current = onSelectPart;

    const fitCamera = (preset: CameraPreset) => {
      const cam = cameraRef.current;
      const ctrl = controlsRef.current;
      const root = rootRef.current;
      if (!cam || !ctrl || !root) return;

      const box = new THREE.Box3().setFromObject(root);
      if (box.isEmpty()) return;
      const center = new THREE.Vector3();
      const size = new THREE.Vector3();
      box.getCenter(center);
      box.getSize(size);
      const maxDim = Math.max(size.x, size.y, size.z, 20);
      const dist = maxDim * 1.95;

      const dirs: Record<CameraPreset, THREE.Vector3> = {
        iso: new THREE.Vector3(0.85, 0.78, 0.92),
        front: new THREE.Vector3(0, 0.08, 1),
        back: new THREE.Vector3(0, 0.08, -1),
        left: new THREE.Vector3(-1, 0.12, 0),
        right: new THREE.Vector3(1, 0.12, 0),
        top: new THREE.Vector3(0, 1, 0.001),
        bottom: new THREE.Vector3(0, -1, 0.001),
        fit: cam.position.clone().sub(ctrl.target).normalize(),
      };
      const dir = dirs[preset].clone().normalize();
      ctrl.target.copy(center);
      cam.position.copy(center).addScaledVector(dir, dist);
      ctrl.update();
    };

    useImperativeHandle(ref, () => ({
      applyCameraPreset: fitCamera,
    }));

    // Initialize WebGL scene once
    useEffect(() => {
      const el = containerRef.current;
      if (!el) return;

      const scene = new THREE.Scene();
      sceneRef.current = scene;

      const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: false });
      renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
      renderer.setSize(el.clientWidth || 800, el.clientHeight || 600);
      renderer.localClippingEnabled = true;
      renderer.toneMapping = THREE.ACESFilmicToneMapping;
      renderer.toneMappingExposure = 1.08;
      el.appendChild(renderer.domElement);
      rendererRef.current = renderer;

      const pmrem = new THREE.PMREMGenerator(renderer);
      const envScene = new RoomEnvironment();
      const envRT = pmrem.fromScene(envScene, 0.04);
      scene.environment = envRT.texture;
      envScene.dispose();
      pmrem.dispose();

      const camera = new THREE.PerspectiveCamera(
        38,
        (el.clientWidth || 800) / (el.clientHeight || 600),
        0.5,
        2500
      );
      camera.position.set(105, 70, 110);
      cameraRef.current = camera;

      const controls = new OrbitControls(camera, renderer.domElement);
      controls.enableDamping = true;
      controls.dampingFactor = 0.07;
      controls.target.set(0, -14, 0);
      controls.update();
      controlsRef.current = controls;

      // Studio lighting
      const key = new THREE.DirectionalLight(0xffffff, 1.5);
      key.position.set(160, 220, 140);
      scene.add(key);
      const fill = new THREE.DirectionalLight(0x93c5fd, 0.75);
      fill.position.set(-140, 80, -100);
      scene.add(fill);
      scene.add(new THREE.AmbientLight(0xffffff, 0.42));

      const grid = new THREE.GridHelper(180, 18, 0x94a3b8, 0xcbd5e1);
      grid.position.y = -52.5;
      scene.add(grid);
      gridRef.current = grid;

      // Root group rotated Z-up -> Three.js Y-up
      const root = new THREE.Group();
      root.rotation.x = -Math.PI / 2;
      scene.add(root);
      rootRef.current = root;

      // Live round GC9A01 display dial overlay seated cleanly on display glass face
      const dialTex = createLiveDialTexture();
      const dialGeo = new THREE.CircleGeometry(16.25, 64);
      const dialMat = new THREE.MeshBasicMaterial({ map: dialTex, side: THREE.DoubleSide });
      const dialMesh = new THREE.Mesh(dialGeo, dialMat);
      dialMesh.position.set(0, 0, 15.55);
      root.add(dialMesh);
      dialMeshRef.current = dialMesh;

      // Raycaster click selection
      const raycaster = new THREE.Raycaster();
      const pointer = new THREE.Vector2();
      let downPos = { x: 0, y: 0 };
      const onDown = (e: PointerEvent) => {
        downPos = { x: e.clientX, y: e.clientY };
      };
      const onUp = (e: PointerEvent) => {
        if (Math.hypot(e.clientX - downPos.x, e.clientY - downPos.y) > 5) return;
        const rect = renderer.domElement.getBoundingClientRect();
        pointer.x = ((e.clientX - rect.left) / rect.width) * 2 - 1;
        pointer.y = -((e.clientY - rect.top) / rect.height) * 2 + 1;
        raycaster.setFromCamera(pointer, camera);
        const hits = raycaster.intersectObjects(root.children, false);
        const hit = hits.find((h) => h.object.userData.partId);
        if (hit) {
          onSelectRef.current(hit.object.userData.partId as string);
        }
      };
      renderer.domElement.addEventListener('pointerdown', onDown);
      renderer.domElement.addEventListener('pointerup', onUp);

      const onResize = () => {
        if (!el) return;
        const w = el.clientWidth || 800;
        const h = el.clientHeight || 600;
        camera.aspect = w / h;
        camera.updateProjectionMatrix();
        renderer.setSize(w, h);
      };
      const ro = new ResizeObserver(onResize);
      ro.observe(el);

      let raf = 0;
      const loop = () => {
        raf = requestAnimationFrame(loop);
        controls.update();
        renderer.render(scene, camera);
      };
      loop();

      return () => {
        cancelAnimationFrame(raf);
        ro.disconnect();
        renderer.domElement.removeEventListener('pointerdown', onDown);
        renderer.domElement.removeEventListener('pointerup', onUp);
        controls.dispose();
        dialTex.dispose();
        dialGeo.dispose();
        dialMat.dispose();
        envRT.dispose();
        renderer.dispose();
        if (renderer.domElement.parentNode === el) {
          el.removeChild(renderer.domElement);
        }
      };
    }, []);

    // Background & grid
    useEffect(() => {
      const scene = sceneRef.current;
      const grid = gridRef.current;
      if (!scene) return;
      const bgHex =
        backgroundTheme === 'studio-dark'
          ? 0x0f172a
          : backgroundTheme === 'blueprint'
            ? 0x0c4a6e
            : 0xf1f5f9;
      scene.background = new THREE.Color(bgHex);
      if (grid) grid.visible = showGrid;
    }, [backgroundTheme, showGrid]);

    // Rebuild meshes when parts / view / shading / explode / clip change
    useEffect(() => {
      const root = rootRef.current;
      if (!root) return;

      // Clear previous STL meshes (keep dialMesh)
      for (let i = root.children.length - 1; i >= 0; i--) {
        const child = root.children[i];
        if (child === dialMeshRef.current) continue;
        root.remove(child);
        if (child instanceof THREE.Mesh || child instanceof THREE.LineSegments) {
          const mat = child.material;
          if (Array.isArray(mat)) mat.forEach((m) => m.dispose());
          else mat.dispose();
        }
      }

      const clipPlanes: THREE.Plane[] = [];
      if (clipAxis !== 'none') {
        const expSpan = 40 * (explodeAmount / 100);
        const t = (clipPercent - 50) / 50; // -1..+1
        if (clipAxis === 'x') clipPlanes.push(new THREE.Plane(new THREE.Vector3(-1, 0, 0), t * 32));
        if (clipAxis === 'y') clipPlanes.push(new THREE.Plane(new THREE.Vector3(0, 0, 1), t * 32));
        if (clipAxis === 'z') {
          const zMin = -52 - expSpan * 0.9;
          const zMax = 24 + expSpan;
          const zCut = zMin + (clipPercent / 100) * (zMax - zMin);
          clipPlanes.push(new THREE.Plane(new THREE.Vector3(0, -1, 0), zCut));
        }
      }

      const pcbPart = parts.find((p) => /03_Dummy_PCB/i.test(p.name));
      const dial = dialMeshRef.current;
      if (dial) {
        const pcbMeta = pcbPart ? getMotoMapsPartMeta(pcbPart.name) : null;
        const dialVisible =
          showLiveDial &&
          Boolean(pcbPart) &&
          (viewMode === 'assembly' ? Boolean(pcbPart?.visible) : selectedPartId === pcbPart?.id);
        dial.visible = dialVisible;
        if (pcbPart && pcbMeta) {
          const dz =
            viewMode === 'assembly'
              ? pcbMeta.baseZ + pcbMeta.explodeZ * (explodeAmount / 100) + 5.95
              : 5.95;
          dial.position.set(0, 0, dz);
          (dial.material as THREE.MeshBasicMaterial).clippingPlanes = clipPlanes;
        }
      }

      const isSingle = viewMode === 'single';
      const activeParts = isSingle
        ? parts.filter((p) => p.id === selectedPartId)
        : parts.filter((p) => p.visible);

      for (const part of activeParts) {
        const meta = getMotoMapsPartMeta(part.name);
        const isSelected = part.id === selectedPartId;
        const mat = createPartMaterial(part.color, part.materialPreset, part.opacity, {
          wireframe: shadingMode === 'wireframe',
          xray: shadingMode === 'xray',
          clippingPlanes: clipPlanes,
        });
        if (isSelected && !isSingle && shadingMode !== 'wireframe') {
          mat.emissive = new THREE.Color(part.color);
          mat.emissiveIntensity = 0.08;
        }
        const mesh = new THREE.Mesh(part.geometry, mat);
        if (isSingle) {
          mesh.position.set(part.transform.x, part.transform.y, part.transform.z);
          mesh.rotation.set(0, 0, 0);
        } else {
          const dz = meta.explodeZ * (explodeAmount / 100);
          mesh.position.set(
            part.transform.x + meta.baseX,
            part.transform.y + meta.baseY,
            part.transform.z + meta.baseZ + dz
          );
          mesh.rotation.order = 'ZXY';
          mesh.rotation.set(meta.baseRotX, meta.baseRotY, meta.baseRotZ);
        }
        mesh.userData.partId = part.id;
        root.add(mesh);

        if (shadingMode === 'shaded-edges' || (isSelected && !isSingle)) {
          const edgeGeo = new THREE.EdgesGeometry(part.geometry, 28);
          const edgeMat = new THREE.LineBasicMaterial({
            color: isSelected ? 0x2563eb : 0x0f172a,
            transparent: true,
            opacity: isSelected ? 0.65 : 0.25,
            clippingPlanes: clipPlanes,
          });
          const lines = new THREE.LineSegments(edgeGeo, edgeMat);
          lines.position.copy(mesh.position);
          lines.rotation.order = 'ZXY';
          lines.rotation.copy(mesh.rotation);
          root.add(lines);
        }
      }
    }, [parts, selectedPartId, viewMode, shadingMode, explodeAmount, clipAxis, clipPercent, showLiveDial]);

    return <div ref={containerRef} className="h-full w-full cursor-grab active:cursor-grabbing" />;
  }
);
