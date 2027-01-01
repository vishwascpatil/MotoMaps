import { Eye, EyeOff, Maximize2, Layers, Trash2 } from 'lucide-react';
import type { StlPartItem, UnitType } from '../types/stl';
import { formatBytes, formatLength, formatNumber } from '../lib/stlUtils';

interface StlGridViewProps {
  parts: StlPartItem[];
  selectedPartId: string | null;
  unit: UnitType;
  onSelectAndInspect: (id: string) => void;
  onToggleVisibility: (id: string) => void;
  onRemovePart: (id: string) => void;
}

export function StlGridView({
  parts,
  selectedPartId,
  unit,
  onSelectAndInspect,
  onToggleVisibility,
  onRemovePart,
}: StlGridViewProps) {
  return (
    <div className="h-full w-full overflow-y-auto bg-slate-100 p-5">
      <div className="mx-auto max-w-7xl">
        <div className="mb-4 flex items-center justify-between">
          <div>
            <h2 className="text-sm font-semibold text-slate-900">
              All Loaded STL Models ({parts.length})
            </h2>
            <p className="text-xs text-slate-500">
              Click any card to open it in interactive 3D Single-Part Inspector
            </p>
          </div>
        </div>

        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
          {parts.map((part) => {
            const isSelected = part.id === selectedPartId;
            return (
              <div
                key={part.id}
                onClick={() => onSelectAndInspect(part.id)}
                className={`group relative flex cursor-pointer flex-col overflow-hidden rounded-2xl border bg-white shadow-xs transition-all ${
                  isSelected
                    ? 'border-sky-400 ring-2 ring-sky-400/25'
                    : 'border-slate-200 hover:border-slate-300 hover:shadow-md'
                }`}
              >
                {/* 3D Rendered Thumbnail */}
                <div className="relative flex aspect-[4/3] items-center justify-center overflow-hidden bg-gradient-to-b from-slate-50 via-slate-100 to-slate-50">
                  {part.thumbnailUrl ? (
                    <img
                      src={part.thumbnailUrl}
                      alt={part.name}
                      className="h-full w-full object-contain p-2 transition-transform duration-300 group-hover:scale-105"
                    />
                  ) : (
                    <div className="flex flex-col items-center gap-2 text-slate-400">
                      <Layers className="h-8 w-8" />
                      <span className="text-xs">Rendering preview…</span>
                    </div>
                  )}

                  {/* Top badges */}
                  <div className="absolute left-2.5 top-2.5 flex items-center gap-1.5">
                    <span
                      className="h-3 w-3 rounded-full border border-slate-900/15 shadow-xs"
                      style={{ backgroundColor: part.color }}
                    />
                    <span className="rounded-md border border-slate-200/80 bg-white/90 px-1.5 py-0.5 font-mono text-[10px] text-slate-700 backdrop-blur">
                      {formatNumber(part.metrics.triangleCount)} tris
                    </span>
                  </div>

                  {/* Quick Hover Actions */}
                  <div
                    className="absolute right-2.5 top-2.5 flex items-center gap-1 opacity-0 transition-opacity group-hover:opacity-100"
                    onClick={(e) => e.stopPropagation()}
                  >
                    <button
                      type="button"
                      title={part.visible ? 'Hide in Assembly' : 'Show in Assembly'}
                      onClick={() => onToggleVisibility(part.id)}
                      className="rounded-lg border border-slate-200 bg-white/95 p-1.5 text-slate-600 shadow-xs hover:border-sky-300 hover:text-sky-700"
                    >
                      {part.visible ? <Eye className="h-3.5 w-3.5" /> : <EyeOff className="h-3.5 w-3.5" />}
                    </button>
                    <button
                      type="button"
                      title="Remove STL"
                      onClick={() => onRemovePart(part.id)}
                      className="rounded-lg border border-slate-200 bg-white/95 p-1.5 text-slate-600 shadow-xs hover:border-rose-300 hover:text-rose-600"
                    >
                      <Trash2 className="h-3.5 w-3.5" />
                    </button>
                  </div>

                  <div className="absolute bottom-2 right-2.5 flex items-center gap-1 rounded-md border border-sky-200 bg-sky-50/95 px-2 py-0.5 text-[10px] font-medium text-sky-700 opacity-0 backdrop-blur transition-opacity group-hover:opacity-100">
                    <Maximize2 className="h-3 w-3" />
                    Open 3D
                  </div>
                </div>

                {/* Metadata Footer */}
                <div className="flex flex-1 flex-col justify-between border-t border-slate-100 p-3">
                  <div>
                    <div className="truncate text-xs font-semibold text-slate-900" title={part.relativePath}>
                      {part.name}
                    </div>
                    {part.relativePath !== part.name && (
                      <div className="mt-0.5 truncate font-mono text-[10px] text-slate-400">
                        {part.relativePath}
                      </div>
                    )}
                  </div>

                  <div className="mt-2.5 flex items-center justify-between font-mono text-[11px] text-slate-600">
                    <span>
                      {formatLength(part.metrics.dimensions.x, unit)} ×{' '}
                      {formatLength(part.metrics.dimensions.y, unit)} ×{' '}
                      {formatLength(part.metrics.dimensions.z, unit)}
                    </span>
                    <span className="text-slate-400">{formatBytes(part.fileSize)}</span>
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      </div>
    </div>
  );
}
