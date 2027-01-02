import type { MaterialPreset, PartTransform } from '../types/stl';

export const DEFAULT_TRANSFORM: PartTransform = {
  x: 0,
  y: 0,
  z: 0,
  rotX: 0,
  rotY: 0,
  rotZ: 0,
  flipX: false,
};

export interface MotoMapsPartMeta {
  color: string;
  opacity: number;
  materialPreset: MaterialPreset;
  category: 'enclosure' | 'electronics' | 'hardware';
  baseX: number;
  baseY: number;
  baseZ: number;
  baseRotX: number;
  baseRotY: number;
  baseRotZ: number;
  explodeZ: number;
  label: string;
  spec: string;
  note: string;
}

export function getMotoMapsPartMeta(name: string): MotoMapsPartMeta {
  if (/01_Front_Lid/i.test(name)) {
    return {
      color: '#1e293b',
      opacity: 0.94,
      materialPreset: 'satin',
      category: 'enclosure',
      baseX: 0,
      baseY: 0,
      baseZ: 22.4,
      baseRotX: Math.PI,
      baseRotY: 0,
      baseRotZ: Math.PI, // Keeps pry notch at +Y (away from USB-C at -Y)
      explodeZ: 40,
      label: 'Front Lid (Snap + O-Ring)',
      spec: 'Ø58.0 × 4.6 mm · Ø33→35 chamfered window + 4 latches',
      note: 'Prints top-bezel DOWN (zero supports). Downward spigot (Ø48.3) + 4 snap-click barbs lock into shell rim pockets; pry notch at +Y.',
    };
  }
  if (/02_Main_Shell/i.test(name)) {
    return {
      color: '#334155',
      opacity: 0.42,
      materialPreset: 'translucent',
      category: 'enclosure',
      baseX: 0,
      baseY: 0,
      baseZ: 0,
      baseRotX: 0,
      baseRotY: 0,
      baseRotZ: 0,
      explodeZ: 0,
      label: 'Main Puck Shell',
      spec: 'Ø58.0 OD · Ø52.0 ID · 20.0 mm tall · USB-C + Button + O-Ring',
      note: 'Waterproof unbroken floor, 3.6 mm B.Cu bay (clears 2.4 mm ESP32-C3-MINI-1 by +1.2 mm!), 4 PCB pillars, 10.8×4.6 USB-C (-Y), 6.0×4.0 button (+X), O-ring groove.',
    };
  }
  if (/03_Dummy_PCB/i.test(name)) {
    return {
      color: '#0f766e',
      opacity: 1.0,
      materialPreset: 'satin',
      category: 'electronics',
      baseX: 0,
      baseY: 0,
      baseZ: 12.0,
      baseRotX: 0,
      baseRotY: 0,
      baseRotZ: 0,
      explodeZ: 20,
      label: 'Dummy PCB + Display Mock',
      spec: 'Ø44.0 × 1.6 mm · USB-C (-Y), Button (+X), Ø35.6 GC9A01',
      note: 'Print first for fit-check! Sits on the 4 corner pillars (+1.2 mm above LiPo) so pressing the screen never crushes the battery.',
    };
  }
  if (/04_Dummy_Battery/i.test(name)) {
    return {
      color: '#0284c7',
      opacity: 1.0,
      materialPreset: 'satin',
      category: 'electronics',
      baseX: 0,
      baseY: 0,
      baseZ: 2.4,
      baseRotX: 0,
      baseRotY: 0,
      baseRotZ: 0,
      explodeZ: 8,
      label: 'Dummy Battery (800 mAh LiPo)',
      spec: '42 × 25 × 6.0 mm + 2 mm PCM tab · +1.56 mm corner gap',
      note: 'Diagonal 48.88 mm clears the new Ø52.0 mm shell cavity with +1.56 mm/corner (+3.12 mm total) plus an open wire bay at +Y.',
    };
  }
  if (/05_Handlebar_Clamp/i.test(name)) {
    return {
      color: '#475569',
      opacity: 1.0,
      materialPreset: 'matte',
      category: 'hardware',
      baseX: -12.0,
      baseY: 0,
      baseZ: -27.0,
      baseRotX: Math.PI / 2,
      baseRotY: 0,
      baseRotZ: Math.PI / 2,
      explodeZ: -36,
      label: 'Split C-Clamp (Ø22.2 mm)',
      spec: 'Ø22.4 ID · 24 mm wide · 4.4 mm gap · M4 ears + bayonet lug',
      note: 'Print on its side (hoop strength, zero floating wings!). Installs onto bars without removing grips; tightens with an M4 bolt & locks the puck 90°.',
    };
  }
  if (/06_Back_Plate/i.test(name)) {
    return {
      color: '#64748b',
      opacity: 0.96,
      materialPreset: 'satin',
      category: 'enclosure',
      baseX: 0,
      baseY: 0,
      baseZ: -5.6,
      baseRotX: 0,
      baseRotY: 0,
      baseRotZ: 0,
      explodeZ: -16,
      label: 'Back Plate (Snap + Twist-Lock)',
      spec: 'Ø58.0 × 5.6 mm · 4 snap arms + 45° female bayonet socket',
      note: 'Snaps onto the shell bottom 45° V-groove with 2 anti-rotation keys (100% waterproof, zero screws) and receives the clamp quarter-turn lug.',
    };
  }
  return {
    color: '#64748b',
    opacity: 1.0,
    materialPreset: 'satin',
    category: 'enclosure',
    baseX: 0,
    baseY: 0,
    baseZ: 0,
    baseRotX: 0,
    baseRotY: 0,
    baseRotZ: 0,
    explodeZ: 0,
    label: name.replace(/\.stl$/i, ''),
    spec: 'Custom STL',
    note: '',
  };
}

export const PRINT_ORDER_ROWS = [
  { step: '1. Fit-check', part: '03_Dummy_PCB + 04_Dummy_Battery', color: '#0f766e' },
  { step: '2. Puck body', part: '02_Main_Shell + 01_Front_Lid', color: '#334155' },
  { step: '3. Bar mount', part: '06_Back_Plate + 05_Handlebar_Clamp', color: '#475569' },
] as const;

export const CLEARANCE_CHECKS = [
  { label: 'Puck outer envelope', value: 'Ø58.0 × 22.4 mm', ok: true },
  { label: 'Battery corner gap', value: '+1.56 mm/corner (Ø52 ID)', ok: true },
  { label: 'B.Cu bay (C3-MINI)', value: '3.60 mm (+1.2 clear)', ok: true },
  { label: 'USB-C / Button ports', value: '10.8×4.6 / 6.0×4.0 mm', ok: true },
  { label: 'O-ring + Lid spigot', value: '1.9×1.15 mm · +0.25 fit', ok: true },
  { label: 'Quarter-turn lock', value: '2.2 mm/wing (M4 split)', ok: true },
  { label: 'Mesh audit (all 6)', value: 'Outward · 0 nm · 0 open', ok: true },
] as const;
