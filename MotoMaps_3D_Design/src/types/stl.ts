import type * as THREE from 'three';

export type StlSourceType = 'folder' | 'upload' | 'sample';

export type MaterialPreset = 'satin' | 'matte' | 'metallic' | 'translucent';

export type ShadingMode = 'solid' | 'shaded-edges' | 'wireframe' | 'xray';

export type ViewMode = 'assembly' | 'single' | 'grid' | 'product';

export type ProductFinishId =
  | 'alpine-sky'
  | 'alpine-fjord'
  | 'obsidian-steel'
  | 'brushed-titanium'
  | 'glacier-glass'
  | 'nordic-pearl';

export type ProductBackdrop = 'studio-soft' | 'studio-dark';

export type UpAxis = 'z' | 'y';

export type OriginMode = 'assembled' | 'raw' | 'lineup';

export type ExplodeMode = 'radial' | 'axial';

export type UnitType = 'mm' | 'cm' | 'in';

export type ClipAxis = 'none' | 'x' | 'y' | 'z';

export type BackgroundTheme = 'studio-dark' | 'blueprint' | 'studio-light';

export type CameraPreset = 'iso' | 'front' | 'back' | 'left' | 'right' | 'top' | 'bottom' | 'fit';

export interface Vec3 {
  x: number;
  y: number;
  z: number;
}

export interface StlPartMetrics {
  triangleCount: number;
  vertexCount: number;
  dimensions: Vec3;
  center: Vec3;
  min: Vec3;
  max: Vec3;
  surfaceArea: number;
  volume: number;
}

export interface PartTransform {
  x: number;
  y: number;
  z: number;
  rotX: number;
  rotY: number;
  rotZ: number;
  flipX: boolean;
}

export interface StlPartItem {
  id: string;
  name: string;
  relativePath: string;
  source: StlSourceType;
  fileSize: number;
  color: string;
  opacity: number;
  visible: boolean;
  materialPreset: MaterialPreset;
  transform: PartTransform;
  geometry: THREE.BufferGeometry;
  metrics: StlPartMetrics;
  thumbnailUrl?: string;
}

export interface ServerStlDescriptor {
  name: string;
  relativePath: string;
  size: number;
  modifiedAt: string;
  url: string;
}
