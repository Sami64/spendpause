import fs from 'node:fs';
import path from 'node:path';
import * as esbuild from 'esbuild';

const rootDir = path.resolve(import.meta.dirname, '..');
const distDir = path.join(rootDir, 'dist');
const publicDir = path.join(rootDir, 'public');
const isRelease = process.env.SPENDPAUSE_RELEASE === '1';

// Read local gitignored App Check debug token ONLY for local dev builds.
let devAppCheckDebugToken = '';
if (!isRelease) {
  if (process.env.APP_CHECK_DEBUG_TOKEN) {
    devAppCheckDebugToken = process.env.APP_CHECK_DEBUG_TOKEN.trim();
  } else {
    const localTokenFile = path.resolve(rootDir, '../firebase/debug-tokens.local.json');
    if (fs.existsSync(localTokenFile)) {
      try {
        const parsed = JSON.parse(fs.readFileSync(localTokenFile, 'utf8'));
        if (typeof parsed.debugToken === 'string') {
          devAppCheckDebugToken = parsed.debugToken.trim();
        }
      } catch {
        // Ignore malformed local file
      }
    }
  }
}

fs.rmSync(distDir, { recursive: true, force: true });
fs.mkdirSync(distDir, { recursive: true });

// Copy static files from public/
function copyRecursive(src, dest) {
  fs.mkdirSync(dest, { recursive: true });
  for (const entry of fs.readdirSync(src, { withFileTypes: true })) {
    const srcPath = path.join(src, entry.name);
    const destPath = path.join(dest, entry.name);
    if (entry.isDirectory()) {
      copyRecursive(srcPath, destPath);
    } else {
      fs.copyFileSync(srcPath, destPath);
    }
  }
}

copyRecursive(publicDir, distDir);

const define = {
  __SPENDPAUSE_APP_CHECK_DEBUG_TOKEN__: JSON.stringify(devAppCheckDebugToken),
  __SPENDPAUSE_IS_DEV__: JSON.stringify(!isRelease),
};

// Build background service worker (ESM)
await esbuild.build({
  entryPoints: [path.join(rootDir, 'src/background/serviceWorker.ts')],
  outfile: path.join(distDir, 'background.js'),
  bundle: true,
  format: 'esm',
  platform: 'browser',
  target: ['chrome139'],
  sourcemap: !isRelease,
  define,
});

// Build side panel (ESM)
await esbuild.build({
  entryPoints: [path.join(rootDir, 'src/sidepanel/sidepanel.ts')],
  outfile: path.join(distDir, 'sidepanel.js'),
  bundle: true,
  format: 'esm',
  platform: 'browser',
  target: ['chrome139'],
  sourcemap: !isRelease,
  define,
});

// Build content script (IIFE so it runs cleanly in isolated content-script world)
await esbuild.build({
  entryPoints: [path.join(rootDir, 'src/content/checkoutCard.ts')],
  outfile: path.join(distDir, 'content.js'),
  bundle: true,
  format: 'iife',
  platform: 'browser',
  target: ['chrome139'],
  sourcemap: !isRelease,
  define,
});

console.log(
  `Built SpendPause extension to ${distDir} (${isRelease ? 'release' : 'dev'}, appCheckDebugTokenConfigured=${Boolean(devAppCheckDebugToken)})`
);
