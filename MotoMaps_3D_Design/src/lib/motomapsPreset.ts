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
  category: 'enclosure' | 'electronics' | 'wiring' | 'hardware';
  explodeZ: number;
  label: string;
  spec: string;
  note: string;
}

export function getMotoMapsPartMeta(name: string): MotoMapsPartMeta {
  if (/01_MotoMaps_Front_Lid/i.test(name)) {
    return {
      color: '#1e293b',
      opacity: 0.94,
      materialPreset: 'satin',
      category: 'enclosure',
      explodeZ: 74,
      label: 'Front Lid (Snap-Click)',
      spec: '78 × 54 × 2.2 mm · 7-clip anti-rattle cradle',
      note: '7 heavy snap-clips (1.05 mm bite) + 360° bezel seating ring hold the 1.28" display tight; 4 outer latches click onto shell.',
    };
  }
  if (/02_MotoMaps_Main_Shell/i.test(name)) {
    return {
      color: '#334155',
      opacity: 0.36,
      materialPreset: 'translucent',
      category: 'enclosure',
      explodeZ: -16,
      label: 'Outer Stack Shell',
      spec: '78 × 54 × 77.8 mm · ONLY Type-C cutout',
      note: 'Snug 10.0 × 4.8 mm Type-C port on left (-X) wall (z=33.2..38.0). All other walls solid & sealed!',
    };
  }
  if (/03_MotoMaps_ESP32_Tray/i.test(name)) {
    return {
      color: '#f59e0b',
      opacity: 0.95,
      materialPreset: 'satin',
      category: 'enclosure',
      explodeZ: 30,
      label: 'Tier 2: ESP32 Slotted Tray (38-pin)',
      spec: '2×19 through-slots @ z=42.0 mm · 7 snap-click clips',
      note: 'Two 52.5 × 4.0 mm slots drop all 38 downward pins + DuPonts into side gutters. Zero screws!',
    };
  }
  if (/04_MotoMaps_Power_Tray/i.test(name)) {
    return {
      color: '#fbbf24',
      opacity: 0.95,
      materialPreset: 'satin',
      category: 'enclosure',
      explodeZ: 12,
      label: 'Tier 1: Power Slotted Tray (pins DOWN)',
      spec: '3 through-slots @ z=30.0 mm · 8 snap-click clips',
      note: 'TP4056 + MT3608 pins drop straight DOWN (+3.7 mm above LiPo Shield); tabs at ±28 mm clear ESP32 pins!',
    };
  }
  if (/12_MotoMaps_LiPo_Shield/i.test(name)) {
    return {
      color: '#94a3b8',
      opacity: 0.92,
      materialPreset: 'satin',
      category: 'enclosure',
      explodeZ: -4,
      label: 'LiPo Protective Shield Plate',
      spec: 'Solid 1.4 mm floor @ z=10.6 mm · 4 snap-tabs',
      note: 'Completely isolates the 800 mAh LiPo pouch below from ALL downward pins & solder tips above!',
    };
  }
  if (/05_MotoMaps_Handlebar_Clamp/i.test(name)) {
    return {
      color: '#475569',
      opacity: 1.0,
      materialPreset: 'matte',
      category: 'enclosure',
      explodeZ: -52,
      label: 'Screwless Quick-Release Clamp',
      spec: 'Ø 22.2 mm C-snap + zip-tie loops · ZERO screws',
      note: 'Slides into rear rail until CLICK — press front tab to pop pod off when parked!',
    };
  }
  if (/06_Comp_GC9A01_Display/i.test(name)) {
    return {
      color: '#94a3b8',
      opacity: 1.0,
      materialPreset: 'metallic',
      category: 'electronics',
      explodeZ: 56,
      label: 'Tier 3: 1.28" GC9A01 TFT',
      spec: 'Dead-center (0,0) · +11.1 mm above ESP tray',
      note: '7-pin DuPont plugs drop at y=−18.2 cleanly outside ESP32-S3 (+4.2 mm gap).',
    };
  }
  if (/07_Comp_ESP32_S3/i.test(name)) {
    return {
      color: '#0f766e',
      opacity: 1.0,
      materialPreset: 'satin',
      category: 'electronics',
      explodeZ: 32,
      label: 'Tier 2: ESP32-S3 (38-pin, Flat)',
      spec: '69.2 × 25.4 mm · 2×19 pins DOWN (z=27.7..44.2)',
      note: 'All 38 downward pins & DuPont plugs drop cleanly past the narrowed Power Tray (Y=±9.4).',
    };
  }
  if (/08_Comp_TP4056/i.test(name)) {
    return {
      color: '#2563eb',
      opacity: 1.0,
      materialPreset: 'satin',
      category: 'electronics',
      explodeZ: 4,
      label: 'Tier 1: TP4056 Type-C (pins DOWN)',
      spec: 'Flat @ z=32.2 mm · 4 pins DOWN (z=15.7..32.2)',
      note: 'Pins & DuPont plugs drop through slotted tray (+3.7 mm above LiPo Shield); left USB-C slot.',
    };
  }
  if (/09_Comp_MT3608/i.test(name)) {
    return {
      color: '#7c3aed',
      opacity: 1.0,
      materialPreset: 'satin',
      category: 'electronics',
      explodeZ: 4,
      label: 'Tier 1: MT3608 5V Boost (pins DOWN)',
      spec: 'Flat @ z=32.2 mm · VIN/VOUT DOWN (z=15.7..32.2)',
      note: 'Lift tray out, tune brass screw to EXACT 5.00 V, snap tray back in! +2.0 mm clear below ESP tray.',
    };
  }
  if (/10_Comp_LiPo_800mAh/i.test(name)) {
    return {
      color: '#0284c7',
      opacity: 1.0,
      materialPreset: 'satin',
      category: 'electronics',
      explodeZ: -10,
      label: 'Tier 0: 800 mAh LiPo',
      spec: 'Flat base @ z=2.0..10.0 mm · padded cradle',
      note: 'Fully shielded under the solid Power Tray floor.',
    };
  }
  if (/11_Comp_Jumper_Wire/i.test(name)) {
    return {
      color: '#e11d48',
      opacity: 1.0,
      materialPreset: 'satin',
      category: 'wiring',
      explodeZ: 42,
      label: 'Female-to-Female DuPont (13)',
      spec: 'Direct TP4056 → MT3608 (no switch) · 15 cm slack',
      note: 'Wires run through open front/back tray channels — zero pinching.',
    };
  }
  return {
    color: '#64748b',
    opacity: 1.0,
    materialPreset: 'satin',
    category: 'electronics',
    explodeZ: 0,
    label: name.replace(/\.stl$/i, ''),
    spec: 'Custom STL',
    note: '',
  };
}

export const DUPONT_WIRING_ROWS = [
  { from: 'LiPo Red (+)', to: 'TP4056 B+', color: '#ef4444' },
  { from: 'LiPo Black (−)', to: 'TP4056 B−', color: '#334155' },
  { from: 'TP4056 OUT+', to: 'MT3608 VIN+ (direct)', color: '#f97316' },
  { from: 'TP4056 OUT−', to: 'MT3608 VIN−', color: '#334155' },
  { from: 'MT3608 VOUT+ (5V)', to: 'ESP32-S3 5V', color: '#dc2626' },
  { from: 'MT3608 VOUT−', to: 'ESP32-S3 GND', color: '#475569' },
  { from: 'TFT VCC / GND', to: 'ESP32 3V3 / GND', color: '#0284c7' },
  { from: 'TFT SCL / SDA', to: 'ESP32 GPIO 12 / 11', color: '#7c3aed' },
  { from: 'TFT DC / CS / RST', to: 'ESP32 GPIO 14 / 10 / 9', color: '#059669' },
] as const;

export const CLEARANCE_CHECKS = [
  { label: 'Screws / bolts / glue', value: 'ZERO (100% tool-free)', ok: true },
  { label: 'Pod outer size', value: '78 × 54 × 77.8 mm', ok: true },
  { label: 'All 3 boards pins DOWN', value: 'ESP32 + TP4056 + MT3608', ok: true },
  { label: 'LiPo isolation shield', value: 'Solid 1.4 mm snap plate', ok: true },
  { label: 'Shell cutouts', value: 'ONLY Type-C (10×4.8)', ok: true },
  { label: 'Other 3 walls', value: '100% solid & sealed', ok: true },
] as const;
