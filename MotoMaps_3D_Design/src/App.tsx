import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  Box,
  CheckCircle2,
  Eye,
  EyeOff,
  Grid2x2,
  Layers,
  Navigation,
  RefreshCw,
  Scissors,
  SlidersHorizontal,
} from 'lucide-react';
import type {
  BackgroundTheme,
  CameraPreset,
  ClipAxis,
  ServerStlDescriptor,
  ShadingMode,
  StlPartItem,
  UnitType,
  ViewMode,
} from './types/stl';
import { formatLength, formatNumber, parseStlBuffer, renderPartThumbnail } from './lib/stlUtils';
import {
  CLEARANCE_CHECKS,
  DEFAULT_TRANSFORM,
  DUPONT_WIRING_ROWS,
  getMotoMapsPartMeta,
} from './lib/motomapsPreset';
import { MotoMapsViewport, type MotoMapsViewportHandle } from './components/MotoMapsViewport';
import { StlGridView } from './components/StlGridView';
import { playSnapClick } from './lib/snapAudio';

export function App() {
  const [parts, setParts] = useState<StlPartItem[]>([]);
  const [selectedPartId, setSelectedPartId] = useState<string | null>(null);
  const [viewMode, setViewMode] = useState<ViewMode>('assembly');
  const [shadingMode, setShadingMode] = useState<ShadingMode>('solid');
  const [explodeAmount, setExplodeAmount] = useState<number>(0);
  const [clipAxis, setClipAxis] = useState<ClipAxis>('none');
  const [clipPercent, setClipPercent] = useState<number>(50);
  const [backgroundTheme, setBackgroundTheme] = useState<BackgroundTheme>('studio-light');
  const [showGrid, setShowGrid] = useState<boolean>(true);
  const [showLiveDial, setShowLiveDial] = useState<boolean>(true);
  const [unit, setUnit] = useState<UnitType>('mm');
  const [scanning, setScanning] = useState<boolean>(false);
  const [status, setStatus] = useState<string | null>(null);

  const viewportRef = useRef<MotoMapsViewportHandle | null>(null);
  const partsRef = useRef<StlPartItem[]>(parts);
  partsRef.current = parts;

  useEffect(() => () => partsRef.current.forEach((p) => p.geometry.dispose()), []);

  const loadFolder = useCallback(async () => {
    setScanning(true);
    try {
      let res = await fetch('/api/stl-files', { cache: 'no-store' });
      const ct = res.headers.get('content-type') ?? '';
      if (!res.ok || !ct.includes('application/json')) {
        res = await fetch('/api/stl-files.json', { cache: 'no-store' });
      }
      if (!res.ok) throw new Error('STL folder scan failed');
      const data = (await res.json()) as { files: ServerStlDescriptor[] };
      const loaded = await Promise.all(
        data.files.map(async (desc) => {
          const r = await fetch(desc.url, { cache: 'no-store' });
          const buf = await r.arrayBuffer();
          const { geometry, metrics } = parseStlBuffer(buf);
          const meta = getMotoMapsPartMeta(desc.name);
          const thumb = renderPartThumbnail(geometry, meta.color, 'z', meta.materialPreset);
          return {
            id: desc.relativePath,
            name: desc.name,
            relativePath: desc.relativePath,
            source: 'folder' as const,
            fileSize: desc.size || buf.byteLength,
            color: meta.color,
            opacity: meta.opacity,
            visible: true,
            materialPreset: meta.materialPreset,
            transform: { ...DEFAULT_TRANSFORM },
            geometry,
            metrics,
            thumbnailUrl: thumb,
          } satisfies StlPartItem;
        })
      );
      partsRef.current.forEach((p) => p.geometry.dispose());
      setParts(loaded);
      setSelectedPartId(loaded[0]?.id ?? null);
      setStatus(`Loaded ${loaded.length} MotoMaps STL files`);
      window.setTimeout(() => viewportRef.current?.applyCameraPreset('iso'), 80);
    } catch {
      setStatus('Could not scan stl-files/');
    } finally {
      setScanning(false);
    }
  }, []);

  useEffect(() => {
    void loadFolder();
  }, [loadFolder]);

  const selectedPart = useMemo(
    () => parts.find((p) => p.id === selectedPartId) ?? null,
    [parts, selectedPartId]
  );
  const selectedMeta = selectedPart ? getMotoMapsPartMeta(selectedPart.name) : null;
  const totalTris = useMemo(() => parts.reduce((s, p) => s + p.metrics.triangleCount, 0), [parts]);

  const toggleVisibility = (id: string) => {
    const target = parts.find((p) => p.id === id);
    if (target) {
      playSnapClick(/Front_Lid/i.test(target.name) ? 'lid' : target.visible ? 'soft' : 'snap');
    }
    setParts((prev) => prev.map((p) => (p.id === id ? { ...p, visible: !p.visible } : p)));
  };

  const snapAllSequentially = () => {
    // Interactive demo: pop all parts out, then click them in one by one with audible snap!
    setExplodeAmount(0);
    setParts((prev) => prev.map((p) => ({ ...p, visible: /Main_Shell/i.test(p.name) })));
    const order = parts
      .filter((p) => !/Main_Shell/i.test(p.name))
      .sort((a, b) => b.name.localeCompare(a.name));
    order.forEach((p, idx) => {
      window.setTimeout(() => {
        setParts((prev) => prev.map((x) => (x.id === p.id ? { ...x, visible: true } : x)));
        setSelectedPartId(p.id);
        playSnapClick(/Front_Lid/i.test(p.name) ? 'lid' : 'snap');
      }, 240 * (idx + 1));
    });
  };

  const soloPart = (id: string) => {
    const target = parts.find((p) => p.id === id);
    const alreadySolo = target?.visible && parts.filter((p) => p.visible).length === 1;
    setParts((prev) => prev.map((p) => ({ ...p, visible: alreadySolo ? true : p.id === id })));
    setSelectedPartId(id);
  };

  const updateOpacity = (id: string, opacity: number) => {
    setParts((prev) => prev.map((p) => (p.id === id ? { ...p, opacity } : p)));
  };

  const rearPart = parts.find((p) => /02_MotoMaps_Main_Shell/i.test(p.name));
  const rearTranslucent = (rearPart?.opacity ?? 1) < 0.8;

  const groupedParts = useMemo(() => {
    const order = ['enclosure', 'electronics', 'wiring', 'hardware'] as const;
    return order
      .map((cat) => ({
        cat,
            title:
          cat === 'enclosure'
            ? '3D-Printable Parts (2 + Clamp)'
            : cat === 'electronics'
              ? 'Components + Header Pins'
              : cat === 'wiring'
                ? 'Female DuPont Harness'
                : 'Fasteners',
        items: parts.filter((p) => getMotoMapsPartMeta(p.name).category === cat),
      }))
      .filter((g) => g.items.length > 0);
  }, [parts]);

  return (
    <div className="flex h-screen w-screen flex-col overflow-hidden bg-slate-100 text-slate-900">
      {/* Top Studio Header */}
      <header className="flex shrink-0 flex-wrap items-center justify-between gap-3 border-b border-slate-200 bg-white px-4 py-2.5 shadow-2xs">
        <div className="flex items-center gap-3">
          <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-gradient-to-br from-blue-600 to-sky-400 text-white shadow-sm">
            <Navigation className="h-5 w-5" />
          </div>
          <div>
            <div className="flex items-center gap-2">
              <h1 className="text-sm font-bold tracking-tight text-slate-900">
                MotoMaps <span className="font-normal text-slate-500">3D Pod Studio</span>
              </h1>
              {parts.length > 0 && (
                <span className="hidden rounded-full border border-slate-200 bg-slate-50 px-2 py-0.5 font-mono text-[10px] text-slate-600 md:inline-block">
                  {parts.length} STLs · {formatNumber(totalTris)} tris
                </span>
              )}
            </div>
            <p className="text-[10.5px] font-medium tracking-[0.14em] text-slate-400 uppercase">
              78 × 54 × 75.8 mm · 100% Screwless · Every Part Snap-Clicks · 15 cm DuPont Ready
            </p>
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          {/* View Mode */}
          <div className="flex rounded-xl border border-slate-200 bg-slate-100 p-0.5">
            {(
              [
                ['assembly', 'Assembly', Layers],
                ['single', 'Single', Box],
                ['grid', 'Gallery', Grid2x2],
              ] as const
            ).map(([mode, label, Icon]) => (
              <button
                key={mode}
                type="button"
                onClick={() => setViewMode(mode)}
                className={`flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium transition ${
                  viewMode === mode
                    ? 'bg-white text-blue-600 shadow-xs'
                    : 'text-slate-600 hover:text-slate-900'
                }`}
              >
                <Icon className="h-3.5 w-3.5" />
                {label}
              </button>
            ))}
          </div>

          <button
            type="button"
            onClick={() => {
              if (!rearPart) return;
              updateOpacity(rearPart.id, rearTranslucent ? 1.0 : 0.42);
            }}
            className={`rounded-lg border px-2.5 py-1.5 text-xs font-medium transition ${
              rearTranslucent
                ? 'border-blue-300 bg-blue-50 text-blue-700'
                : 'border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
            }`}
          >
            {rearTranslucent ? 'Shell: See-Through' : 'Shell: Solid'}
          </button>

          <button
            type="button"
            onClick={() => setShowLiveDial((v) => !v)}
            className={`rounded-lg border px-2.5 py-1.5 text-xs font-medium transition ${
              showLiveDial
                ? 'border-sky-300 bg-sky-50 text-sky-700'
                : 'border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
            }`}
          >
            Live Dial
          </button>

          <button
            type="button"
            onClick={snapAllSequentially}
            className="rounded-lg bg-blue-600 px-2.5 py-1.5 text-xs font-semibold text-white shadow-xs transition hover:bg-blue-700"
            title="Watch and hear each component click into place"
          >
            Click-to-Snap Demo
          </button>

          <button
            type="button"
            onClick={() => void loadFolder()}
            disabled={scanning}
            className="flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
          >
            <RefreshCw className={`h-3.5 w-3.5 ${scanning ? 'animate-spin' : ''}`} />
            Rescan
          </button>
        </div>
      </header>

      {/* Main 3-Pane CAD Workspace */}
      <div className="flex min-h-0 flex-1 overflow-hidden">
        {/* Left Parts Sidebar */}
        <aside className="flex w-72 shrink-0 flex-col border-r border-slate-200 bg-white">
          <div className="flex items-center justify-between border-b border-slate-100 px-3 py-2">
            <span className="text-[11px] font-bold tracking-wider text-slate-400 uppercase">
              Pod Assembly Parts
            </span>
            <button
              type="button"
              onClick={() => setParts((prev) => prev.map((p) => ({ ...p, visible: true })))}
              className="text-[11px] font-semibold text-blue-600 hover:text-blue-700"
            >
              Show All
            </button>
          </div>
          <div className="flex-1 overflow-y-auto p-2">
            {groupedParts.map((group) => (
              <div key={group.cat} className="mb-3">
                <div className="px-2 pb-1 text-[10px] font-bold tracking-wider text-slate-400 uppercase">
                  {group.title}
                </div>
                <div className="space-y-1">
                  {group.items.map((part) => {
                    const meta = getMotoMapsPartMeta(part.name);
                    const active = part.id === selectedPartId;
                    return (
                      <div
                        key={part.id}
                        onClick={() => {
                          setSelectedPartId(part.id);
                          playSnapClick(/Front_Lid/i.test(part.name) ? 'lid' : 'soft');
                        }}
                        onDoubleClick={() => soloPart(part.id)}
                        className={`flex cursor-pointer items-center gap-2 rounded-xl border px-2 py-1.5 transition ${
                          active
                            ? 'border-blue-300 bg-blue-50/70'
                            : 'border-transparent hover:border-slate-200 hover:bg-slate-50'
                        }`}
                      >
                        <span
                          className="h-3 w-3 shrink-0 rounded-full border border-black/10"
                          style={{ backgroundColor: part.color }}
                        />
                        <div className="min-w-0 flex-1">
                          <div className="truncate text-xs font-semibold text-slate-800">
                            {meta.label}
                          </div>
                          <div className="truncate font-mono text-[10px] text-slate-400">
                            {formatLength(part.metrics.dimensions.x, unit)} ×{' '}
                            {formatLength(part.metrics.dimensions.y, unit)} ×{' '}
                            {formatLength(part.metrics.dimensions.z, unit)}
                          </div>
                        </div>
                        <button
                          type="button"
                          onClick={(e) => {
                            e.stopPropagation();
                            toggleVisibility(part.id);
                          }}
                          className="rounded-md p-1 text-slate-400 hover:bg-slate-200/70 hover:text-slate-700"
                          title="Toggle visibility (double-click row to solo)"
                        >
                          {part.visible ? (
                            <Eye className="h-3.5 w-3.5" />
                          ) : (
                            <EyeOff className="h-3.5 w-3.5 text-slate-300" />
                          )}
                        </button>
                      </div>
                    );
                  })}
                </div>
              </div>
            ))}
          </div>
        </aside>

        {/* Center 3D Viewport / Gallery */}
        <main className="relative flex min-w-0 flex-1 flex-col bg-slate-100">
          {viewMode === 'grid' ? (
            <StlGridView
              parts={parts}
              selectedPartId={selectedPartId}
              unit={unit}
              onSelectAndInspect={(id) => {
                setSelectedPartId(id);
                setViewMode('single');
              }}
              onToggleVisibility={toggleVisibility}
              onRemovePart={() => {}}
            />
          ) : (
            <>
              <div className="relative min-h-0 flex-1">
                <MotoMapsViewport
                  ref={viewportRef}
                  parts={parts}
                  selectedPartId={selectedPartId}
                  viewMode={viewMode}
                  shadingMode={shadingMode}
                  explodeAmount={explodeAmount}
                  clipAxis={clipAxis}
                  clipPercent={clipPercent}
                  backgroundTheme={backgroundTheme}
                  showGrid={showGrid}
                  showLiveDial={showLiveDial}
                  onSelectPart={(id) => {
                    setSelectedPartId(id);
                    const p = parts.find((x) => x.id === id);
                    playSnapClick(p && /Front_Lid/i.test(p.name) ? 'lid' : 'soft');
                  }}
                />

                {/* Top-left quick camera pills */}
                <div className="absolute left-3 top-3 flex flex-wrap gap-1 rounded-xl border border-slate-200/90 bg-white/90 p-1 shadow-xs backdrop-blur">
                  {(['iso', 'front', 'back', 'left', 'right', 'top'] as CameraPreset[]).map((p) => (
                    <button
                      key={p}
                      type="button"
                      onClick={() => viewportRef.current?.applyCameraPreset(p)}
                      className="rounded-lg px-2 py-1 text-[11px] font-medium capitalize text-slate-600 hover:bg-blue-50 hover:text-blue-700"
                    >
                      {p}
                    </button>
                  ))}
                </div>

                {status && (
                  <div className="absolute bottom-3 left-1/2 -translate-x-1/2 rounded-full border border-slate-200 bg-white/95 px-3 py-1 text-xs font-medium text-slate-700 shadow-sm">
                    {status}
                  </div>
                )}
              </div>

              {/* Bottom Docked Explode & Cutaway Bar */}
              <div className="flex shrink-0 flex-wrap items-center gap-4 border-t border-slate-200 bg-white px-4 py-2.5">
                <div className="flex items-center gap-2">
                  <SlidersHorizontal className="h-3.5 w-3.5 text-blue-600" />
                  <span className="text-xs font-semibold text-slate-700">Explode</span>
                  <input
                    type="range"
                    min={0}
                    max={100}
                    value={explodeAmount}
                    onChange={(e) => setExplodeAmount(Number(e.target.value))}
                    className="w-28 accent-blue-600"
                  />
                  <span className="w-8 font-mono text-[11px] text-slate-500">{explodeAmount}%</span>
                </div>

                <div className="h-4 w-px bg-slate-200" />

                <div className="flex items-center gap-1.5">
                  <Scissors className="h-3.5 w-3.5 text-amber-600" />
                  <span className="text-xs font-semibold text-slate-700">Cutaway</span>
                  {(['none', 'x', 'y', 'z'] as ClipAxis[]).map((ax) => (
                    <button
                      key={ax}
                      type="button"
                      onClick={() => setClipAxis(ax)}
                      className={`rounded-md px-2 py-0.5 text-[11px] font-semibold uppercase ${
                        clipAxis === ax
                          ? 'bg-amber-500 text-white'
                          : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                      }`}
                    >
                      {ax}
                    </button>
                  ))}
                  {clipAxis !== 'none' && (
                    <input
                      type="range"
                      min={5}
                      max={95}
                      value={clipPercent}
                      onChange={(e) => setClipPercent(Number(e.target.value))}
                      className="w-24 accent-amber-500"
                    />
                  )}
                </div>

                <div className="h-4 w-px bg-slate-200" />

                <div className="flex items-center gap-1">
                  {(['solid', 'shaded-edges', 'wireframe', 'xray'] as ShadingMode[]).map((sm) => (
                    <button
                      key={sm}
                      type="button"
                      onClick={() => setShadingMode(sm)}
                      className={`rounded-md px-2 py-0.5 text-[11px] font-medium capitalize ${
                        shadingMode === sm
                          ? 'bg-slate-900 text-white'
                          : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                      }`}
                    >
                      {sm === 'shaded-edges' ? 'Edges' : sm}
                    </button>
                  ))}
                </div>
              </div>
            </>
          )}
        </main>

        {/* Right Inspector & DuPont Clearance Panel */}
        <aside className="flex w-80 shrink-0 flex-col overflow-y-auto border-l border-slate-200 bg-white p-3.5">
          {selectedPart && selectedMeta && (
            <div className="mb-4 rounded-2xl border border-slate-200 bg-slate-50/70 p-3">
              <div className="flex items-center gap-2">
                <span
                  className="h-3.5 w-3.5 rounded-full border border-black/10"
                  style={{ backgroundColor: selectedPart.color }}
                />
                <div className="truncate text-xs font-bold text-slate-900">{selectedMeta.label}</div>
              </div>
              <div className="mt-1 font-mono text-[10.5px] text-slate-500">{selectedMeta.spec}</div>
              <p className="mt-2 text-[11.5px] leading-relaxed text-slate-600">
                {selectedMeta.note}
              </p>
              <div className="mt-2.5 flex items-center gap-2">
                <span className="text-[11px] font-medium text-slate-500">Opacity</span>
                <input
                  type="range"
                  min={0.15}
                  max={1}
                  step={0.05}
                  value={selectedPart.opacity}
                  onChange={(e) => updateOpacity(selectedPart.id, Number(e.target.value))}
                  className="flex-1 accent-blue-600"
                />
                <span className="w-8 font-mono text-[10px] text-slate-500">
                  {Math.round(selectedPart.opacity * 100)}%
                </span>
              </div>
            </div>
          )}

          {/* DuPont Jumper Clearance Report */}
          <div className="mb-4 rounded-2xl border border-emerald-200 bg-emerald-50/60 p-3">
            <div className="mb-2 flex items-center gap-1.5 text-[11px] font-bold tracking-wider text-emerald-800 uppercase">
              <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600" />
              DuPont Jumper Clearance
            </div>
            <div className="space-y-1.5">
              {CLEARANCE_CHECKS.map((row) => (
                <div key={row.label} className="flex items-center justify-between text-[11.5px]">
                  <span className="text-slate-600">{row.label}</span>
                  <span className="font-mono font-semibold text-emerald-700">{row.value}</span>
                </div>
              ))}
            </div>
          </div>

          {/* Female-to-Female Jumper Wiring Chart */}
          <div className="mb-4 rounded-2xl border border-slate-200 bg-white p-3">
            <div className="mb-2 text-[11px] font-bold tracking-wider text-slate-500 uppercase">
              Female Jumper Wiring Guide
            </div>
            <div className="space-y-1.5">
              {DUPONT_WIRING_ROWS.map((w) => (
                <div key={w.from} className="flex items-center gap-2 text-[11px]">
                  <span
                    className="h-2 w-2 shrink-0 rounded-full"
                    style={{ backgroundColor: w.color }}
                  />
                  <span className="truncate font-medium text-slate-700">{w.from}</span>
                  <span className="text-slate-400">→</span>
                  <span className="ml-auto shrink-0 font-mono text-[10.5px] text-slate-600">
                    {w.to}
                  </span>
                </div>
              ))}
            </div>
          </div>

          {/* Display Options */}
          <div className="rounded-2xl border border-slate-200 bg-slate-50 p-3 text-[11.5px]">
            <div className="mb-2 flex items-center justify-between">
              <span className="font-semibold text-slate-700">Units</span>
              <div className="flex gap-1">
                {(['mm', 'cm', 'in'] as UnitType[]).map((u) => (
                  <button
                    key={u}
                    type="button"
                    onClick={() => setUnit(u)}
                    className={`rounded px-2 py-0.5 font-mono text-[10.5px] ${
                      unit === u ? 'bg-blue-600 text-white' : 'bg-white text-slate-600'
                    }`}
                  >
                    {u}
                  </button>
                ))}
              </div>
            </div>
            <div className="mb-2 flex items-center justify-between">
              <span className="font-semibold text-slate-700">Backdrop</span>
              <select
                value={backgroundTheme}
                onChange={(e) => setBackgroundTheme(e.target.value as BackgroundTheme)}
                className="rounded border border-slate-200 bg-white px-2 py-0.5 text-[11px]"
              >
                <option value="studio-light">Studio Light</option>
                <option value="studio-dark">Studio Dark</option>
                <option value="blueprint">Blueprint</option>
              </select>
            </div>
            <label className="flex cursor-pointer items-center justify-between">
              <span className="font-semibold text-slate-700">Show Grid</span>
              <input
                type="checkbox"
                checked={showGrid}
                onChange={(e) => setShowGrid(e.target.checked)}
                className="accent-blue-600"
              />
            </label>
          </div>
        </aside>
      </div>
    </div>
  );
}
export default App;
