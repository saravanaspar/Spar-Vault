'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../../web/spar_offline.js'), 'utf8');
const SCOPE = 'https://vault.example/';

// Loads the real worker against in-memory caches and a scripted network.
function load(respond) {
  const stores = new Map(), handlers = {}, requested = [];
  const caches = {
    async open(name) {
      if (!stores.has(name)) stores.set(name, new Map());
      const store = stores.get(name);
      return {match: async url => store.get(url), put: async (url, response) => { store.set(url, response); }};
    },
    keys: async () => [...stores.keys()],
    delete: async name => stores.delete(name),
  };
  const fetch = async request => {
    const url = typeof request === 'string' ? request : request.url;
    requested.push(url);
    const {status = 200, type = 'text/javascript', redirected = false, cacheControl = 'no-cache'} = respond(url) ?? {};
    return {
      status, redirected, type: 'basic', url,
      headers: new Headers({'content-type': type, 'cache-control': cacheControl}),
      clone() { return this; },
    };
  };
  const self = {
    registration: {scope: SCOPE}, skipWaiting: async () => {}, clients: {claim: async () => {}},
    addEventListener: (name, handler) => { handlers[name] = handler; },
  };
  vm.runInNewContext(source, {self, caches, fetch, Request, URL, Intl, Set, Promise, Error});
  const run = async (name, event = {}) => {
    let result;
    handlers[name]({...event, waitUntil: p => { result = p; }, respondWith: p => { result = p; }});
    return result;
  };
  return {run, stores, requested, get: url => run('fetch', {request: {method: 'GET', url: SCOPE + url}})};
}
const page = url => url === SCOPE ? {type: 'text/html; charset=utf-8'} : undefined;
const cached = worker => [...worker.stores.get('spar-static-dev')?.keys() ?? []];

test('install caches the app and only one renderer', async () => {
  const worker = load(page);
  await worker.run('install');
  assert(cached(worker).includes(SCOPE));
  assert(cached(worker).includes(SCOPE + 'main.dart.js'));
  assert.equal(cached(worker).filter(url => url.endsWith('.wasm')).length, 1);
});

test('a missing optional file does not cancel offline support', async () => {
  const worker = load(url => url.endsWith('assets/NOTICES') ? {status: 404} : page(url));
  await worker.run('install');
  assert(cached(worker).includes(SCOPE + 'main.dart.js'));
  assert(!cached(worker).includes(SCOPE + 'assets/NOTICES'));
});

test('a missing core file cancels install and leaves no partial cache', async () => {
  const worker = load(url => url.endsWith('main.dart.js') ? {status: 404} : page(url));
  await assert.rejects(worker.run('install'), /main\.dart\.js/);
  assert.equal(worker.stores.size, 0);
});

test('a home page served in place of a missing file is refused', async () => {
  const worker = load(url => url.endsWith('main.dart.js') ? {type: 'text/html'} : page(url));
  await assert.rejects(worker.run('install'), /main\.dart\.js/);
});

test('hosts that redirect /index.html still work, online and offline', async () => {
  const worker = load(url => url.endsWith('index.html') ? {redirected: true} : page(url));
  await worker.run('install');
  assert(!worker.requested.includes(SCOPE + 'index.html'));
  assert.equal((await worker.get('index.html')).url, SCOPE);
});

test('fallback fonts are cached on first use and nothing else is', async () => {
  const worker = load(page), font = 'assets/fallback_fonts/notosansjp/v52/abc.woff2';
  await worker.get(font);
  await worker.get(font);
  assert.equal(worker.requested.length, 1);
  assert.equal(await worker.get('backup.svlt'), undefined);
  assert.equal(await worker.get('main.dart.js?token=1'), undefined);
  assert.equal(await worker.get('assets/fallback_fonts/../backup.svlt'), undefined);
  assert.equal(await worker.run('fetch', {request: {method: 'POST', url: SCOPE}}), undefined);
});

test('private responses are never stored', async () => {
  const worker = load(() => ({cacheControl: 'private'}));
  await worker.get('main.dart.js');
  assert.deepEqual(cached(worker), []);
});

test('activation removes only older app caches', async () => {
  const worker = load(page);
  for (const name of ['spar-static-0.2.8', 'someone-else', 'spar-static-dev']) worker.stores.set(name, new Map());
  await worker.run('activate');
  assert.deepEqual([...worker.stores.keys()], ['someone-else', 'spar-static-dev']);
});
