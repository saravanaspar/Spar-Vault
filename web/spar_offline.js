'use strict';

// Public app files only. No vault, backup, transfer or API response is cached.
// scripts/prepare_web.py replaces this name with the version and a content
// hash, and refuses to finish if a listed file is missing from the build.
const CACHE = 'spar-static-dev';

// The app cannot start offline without these.
const CORE = [
  '', 'flutter_bootstrap.js', 'main.dart.js', 'spar_integrations.js',
  'manifest.json', 'favicon.png', 'icons/Icon-192.png',
  'assets/FontManifest.json', 'assets/AssetManifest.bin',
  'assets/AssetManifest.bin.json', 'assets/fonts/MaterialIcons-Regular.otf',
  'assets/assets/branding/app_icon.png',
  'assets/assets/fonts/Inter-Regular.ttf',
  'assets/assets/fonts/Inter-SemiBold.ttf',
  'assets/assets/fonts/DejaVuSansMono.ttf',
  'assets/shaders/ink_sparkle.frag', 'assets/shaders/stretch_effect.frag'
];
// Useful offline, but one failure here must not cancel offline support.
const OPTIONAL = [
  'icons/Icon-512.png', 'icons/Icon-maskable-192.png',
  'icons/Icon-maskable-512.png', 'assets/LICENSE', 'assets/NOTICES',
  'assets/assets/fonts/LICENSE.txt',
  'assets/third_party/licenses/Flutter.txt',
  'assets/third_party/licenses/Inter-OFL.txt',
  'assets/third_party/licenses/Noto-OFL.txt',
  'assets/third_party/licenses/ZXing-Apache-2.0.txt',
  'assets/third_party/licenses/libfido2.txt'
];
const CANVASKIT = ['canvaskit/canvaskit.js', 'canvaskit/canvaskit.wasm'];
const CANVASKIT_CHROMIUM = [
  'canvaskit/chromium/canvaskit.js', 'canvaskit/chromium/canvaskit.wasm'
];

// Download only the renderer this browser uses, as flutter.js does. The other
// one stays allowed, so it is still cached if the page asks for it.
const chromium = typeof Intl.v8BreakIterator !== 'undefined' &&
  typeof Intl.Segmenter !== 'undefined';
const SCOPE = self.registration.scope;
const absolute = path => new URL(path, SCOPE).href;
const REQUIRED = [...CORE, ...(chromium ? CANVASKIT_CHROMIUM : CANVASKIT)].map(absolute);
const EXTRA = OPTIONAL.map(absolute);
const ALLOWED = new Set([
  ...REQUIRED, ...EXTRA, ...CANVASKIT.map(absolute), ...CANVASKIT_CHROMIUM.map(absolute)
]);
// Bundled Noto subsets, fetched only when an item uses their characters.
const FONTS = absolute('assets/fallback_fonts/');
const fallbackFont = url => url.startsWith(FONTS) &&
  /^[a-z0-9]+\/v[0-9]+\/[A-Za-z0-9_.-]+\.woff2$/.test(url.slice(FONTS.length));

// Some hosts answer a missing file with the home page and status 200.
const wrongPage = (url, response) => url !== absolute('') &&
  /^text\/html\b/i.test(response.headers.get('content-type') || '');
const acceptable = (url, response) => response.status === 200 &&
  !response.redirected && response.type === 'basic' && response.url === url &&
  !/\b(no-store|private)\b/i.test(response.headers.get('cache-control') || '') &&
  !wrongPage(url, response);

const store = async (cache, url) => {
  // 'no-cache' revalidates, so files the page just downloaded are reused.
  const response = await fetch(new Request(url, {cache: 'no-cache', credentials: 'omit'}));
  if (!acceptable(url, response)) throw new Error('Public file unavailable: ' + url);
  await cache.put(url, response);
};

self.addEventListener('install', event => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    try {
      await Promise.all(REQUIRED.map(url => store(cache, url)));
    } catch (error) {
      await caches.delete(CACHE);
      throw error;
    }
    await Promise.allSettled(EXTRA.map(url => store(cache, url)));
    await self.skipWaiting();
  })());
});
self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    for (const name of await caches.keys()) {
      if (name.startsWith('spar-static-') && name !== CACHE) await caches.delete(name);
    }
    await self.clients.claim();
  })());
});
self.addEventListener('fetch', event => {
  if (event.request.method !== 'GET') return;
  // Hosts may redirect /index.html to /, so both use the one cached page.
  const url = event.request.url === absolute('index.html') ? absolute('') : event.request.url;
  if (!ALLOWED.has(url) && !fallbackFont(url)) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    const cached = await cache.match(url);
    if (cached) return cached;
    const response = await fetch(event.request);
    if (acceptable(url, response)) await cache.put(url, response.clone());
    return response;
  })());
});
