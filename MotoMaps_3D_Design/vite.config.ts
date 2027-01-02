import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import type { IncomingMessage, ServerResponse } from 'node:http';
import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

interface ScannedStlFile {
  name: string;
  relativePath: string;
  size: number;
  modifiedAt: string;
  url: string;
}

function scanStlDirectory(rootDir: string, currentDir = rootDir): ScannedStlFile[] {
  if (!fs.existsSync(currentDir)) return [];
  const entries = fs.readdirSync(currentDir, { withFileTypes: true });
  const results: ScannedStlFile[] = [];

  for (const entry of entries) {
    const fullPath = path.join(currentDir, entry.name);
    if (entry.isDirectory()) {
      results.push(...scanStlDirectory(rootDir, fullPath));
    } else if (entry.isFile() && /\.stl$/i.test(entry.name)) {
      const stat = fs.statSync(fullPath);
      const rel = path.relative(rootDir, fullPath).split(path.sep).join('/');
      const encodedRel = rel
        .split('/')
        .map((segment) => encodeURIComponent(segment))
        .join('/');
      results.push({
        name: entry.name,
        relativePath: rel,
        size: stat.size,
        modifiedAt: stat.mtime.toISOString(),
        url: `/pcb-enclosure-stl/${encodedRel}`,
      });
    }
  }

  return results.sort((a, b) =>
    a.relativePath.localeCompare(b.relativePath, undefined, { numeric: true, sensitivity: 'base' })
  );
}

function createStlMiddleware(stlDir: string) {
  return (req: IncomingMessage, res: ServerResponse, next: () => void) => {
    const reqUrl = req.url ?? '';
    const pathname = reqUrl.split('?')[0];

    if (pathname === '/api/stl-files') {
      if (!fs.existsSync(stlDir)) {
        fs.mkdirSync(stlDir, { recursive: true });
      }
      const files = scanStlDirectory(stlDir);
      res.statusCode = 200;
      res.setHeader('Content-Type', 'application/json; charset=utf-8');
      res.setHeader('Cache-Control', 'no-store');
      res.end(JSON.stringify({ directory: 'pcb-enclosure-stl', files }));
      return;
    }

    if (pathname.startsWith('/pcb-enclosure-stl/')) {
      const encodedRel = pathname.slice('/pcb-enclosure-stl/'.length);
      const decodedSegments = encodedRel
        .split('/')
        .filter(Boolean)
        .map((seg) => {
          try {
            return decodeURIComponent(seg);
          } catch {
            return seg;
          }
        });
      const candidatePath = path.resolve(stlDir, ...decodedSegments);
      const relativeFromRoot = path.relative(stlDir, candidatePath);

      if (
        relativeFromRoot.startsWith('..') ||
        path.isAbsolute(relativeFromRoot) ||
        !/\.stl$/i.test(candidatePath)
      ) {
        res.statusCode = 403;
        res.end('Forbidden');
        return;
      }

      if (!fs.existsSync(candidatePath) || !fs.statSync(candidatePath).isFile()) {
        res.statusCode = 404;
        res.end('STL file not found');
        return;
      }

      const stat = fs.statSync(candidatePath);
      res.statusCode = 200;
      res.setHeader('Content-Type', 'model/stl');
      res.setHeader('Content-Length', String(stat.size));
      res.setHeader('Cache-Control', 'no-store');
      fs.createReadStream(candidatePath).pipe(res);
      return;
    }

    next();
  };
}

function localStlDirectoryPlugin(): Plugin {
  const rootDir = path.dirname(fileURLToPath(import.meta.url));
  const stlDir = path.resolve(rootDir, 'pcb-enclosure-stl');
  let outDir = path.resolve(rootDir, 'dist');

  return {
    name: 'local-stl-directory-plugin',
    configResolved(config) {
      outDir = path.resolve(rootDir, config.build.outDir);
    },
    configureServer(server) {
      if (!fs.existsSync(stlDir)) {
        fs.mkdirSync(stlDir, { recursive: true });
      }
      server.middlewares.use(createStlMiddleware(stlDir));
    },
    configurePreviewServer(server) {
      server.middlewares.use(createStlMiddleware(stlDir));
    },
    closeBundle() {
      const files = scanStlDirectory(stlDir);
      const apiDir = path.join(outDir, 'api');
      const distStlDir = path.join(outDir, 'pcb-enclosure-stl');
      fs.mkdirSync(apiDir, { recursive: true });
      fs.mkdirSync(distStlDir, { recursive: true });
      fs.writeFileSync(
        path.join(apiDir, 'stl-files.json'),
        JSON.stringify({ directory: 'pcb-enclosure-stl', files }, null, 2),
        'utf-8'
      );
      for (const file of files) {
        const src = path.join(stlDir, file.relativePath);
        const dst = path.join(distStlDir, file.relativePath);
        fs.mkdirSync(path.dirname(dst), { recursive: true });
        fs.copyFileSync(src, dst);
      }
    },
  };
}

export default defineConfig({
  plugins: [react(), tailwindcss(), localStlDirectoryPlugin()],
  server: {
    host: true,
    port: 5173,
    strictPort: true,
    open: false,
  },
});
