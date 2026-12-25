const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../../web/spar_integrations.js'), 'utf8');

function createHarness(respond) {
  // The page asks for host.json as soon as it loads.
  const fetch = async (path, options) => path === 'host.json' ? { json: async () => ({}) } : respond(path, options);
  const settings = new Map();
  const copies = new Map();
  const stores = {
    settings: {
      put(val, key) { settings.set(key, val); },
      get(key) {
        const req = {};
        queueMicrotask(() => { req.result = settings.get(key); req.onsuccess?.(); });
        return req;
      },
    },
    copies: {
      put(val, key) { copies.set(key, val); },
      delete(key) { copies.delete(key); },
      get(key) {
        const req = {};
        queueMicrotask(() => { req.result = copies.get(key); req.onsuccess?.(); });
        return req;
      },
      getAllKeys() {
        const req = {};
        queueMicrotask(() => { req.result = [...copies.keys()]; req.onsuccess?.(); });
        return req;
      },
    },
  };
  const indexedDB = {
    open() {
      const req = {};
      const db = {
        close() {},
        transaction(name) {
          const tx = {
            objectStore: () => stores[name],
          };
          setTimeout(() => tx.oncomplete?.(), 0);
          return tx;
        },
      };
      queueMicrotask(() => { req.result = db; req.onsuccess?.(); });
      return req;
    },
  };
  const window = {};
  const context = vm.createContext({
    window,
    fetch,
    Uint8Array,
    TextDecoder,
    Blob: class FakeBlob {
      constructor(parts) { this.textValue = parts.join(''); }
    },
    crypto: { randomUUID: () => crypto.randomUUID() },
    indexedDB,
    queueMicrotask,
    setTimeout,
  });
  vm.runInContext(source, context);
  return { window, settings, copies };
}

test('browser-storage keeps only the latest 3 backups and skips duplicates', async () => {
  const { window, copies } = createHarness();
  const id = 'a'.repeat(32);
  for (let i = 0; i < 9; i++) {
    await window.sparBackupWrite('browser-storage', `encrypted-${i}`, id);
  }
  const listed = JSON.parse(await window.sparBackupList(id));
  const values = await Promise.all(listed.map((k) => window.sparBackupRead(k)));
  assert.deepEqual(values, ['encrypted-8', 'encrypted-7', 'encrypted-6']);
  await window.sparBackupWrite('browser-storage', 'encrypted-8', id);
  assert.equal(copies.size, 3);
});

test('a cloud copy clears this vault\'s browser copies, but only once it is saved', async () => {
  const requests = [];
  let status = 503;
  const { window, copies } = createHarness(async (path, options) => {
    requests.push([options.method, path, options.headers.authorization, options.body]);
    return { ok: status === 200, status };
  });
  const id = 'a'.repeat(32), code = 'ABCDEFGHIJKLMNOPQRST';
  await window.sparBackupWrite('browser-storage', 'mine', id);
  await window.sparBackupWrite('browser-storage', 'other', 'b'.repeat(32));
  await assert.rejects(window.sparBackupWrite('cloud:' + code, 'newer', id));
  status = 401;
  await assert.rejects(window.sparBackupWrite('cloud:' + code, 'newer', id));
  assert.equal(copies.size, 2);
  status = 200;
  await window.sparBackupWrite('cloud:' + code, 'newer', id);
  assert.deepEqual([...copies.values()], ['other']);
  assert.deepEqual(requests.at(-1), ['PUT', 'backup/' + id, 'Bearer ' + code, 'newer']);
  await assert.rejects(window.sparBackupWrite('cloud:short', 'newer', id));
  assert.equal(requests.length, 3);
});

test('browser-directory keeps only the latest 7 backups and skips duplicates', async () => {
  const { window, settings } = createHarness();
  const files = new Map();
  const handle = {
    async queryPermission() { return 'granted'; },
    async *entries() {
      for (const name of files.keys()) {
        yield [name, { kind: 'file' }];
      }
    },
    async getFileHandle(name, opts) {
      if (!files.has(name) && opts?.create) {
        files.set(name, '');
      }
      return {
        async getFile() {
          return { async text() { return files.get(name); } };
        },
        async createWritable() {
          let pending = '';
          return {
            async write(blob) { pending = blob.textValue; },
            async close() { files.set(name, pending); },
            async abort() {},
          };
        },
      };
    },
    async removeEntry(name) { files.delete(name); },
  };
  settings.set('directory', handle);
  const id = 'b'.repeat(32);
  const untouched = [
    'spar-vault-master-key.txt', 'spar-vault-35.svlt', 'notes.json',
    `spar-auto-${id}-0000000000000001-${crypto.randomUUID()}.svlt`,
    `spar-auto-${'c'.repeat(32)}-0000000000000001-${crypto.randomUUID()}.svlt.json`,
  ];
  const others = new Map(untouched.map((name) => [name, 'mine']));
  others.forEach((value, name) => files.set(name, value));
  const automatic = () => [...files.entries()].filter(([name]) => !others.has(name));
  for (let i = 0; i < 9; i++) {
    await window.sparBackupWrite('browser-directory', `dir-encrypted-${i}`, id);
  }
  assert.equal(automatic().length, 7);
  assert.ok(automatic().every(([name]) => name.endsWith('.svlt.json')));
  const retainedValues = automatic()
    .sort((a, b) => b[0].localeCompare(a[0]))
    .map(([, v]) => v);
  assert.deepEqual(retainedValues, [
    'dir-encrypted-8',
    'dir-encrypted-7',
    'dir-encrypted-6',
    'dir-encrypted-5',
    'dir-encrypted-4',
    'dir-encrypted-3',
    'dir-encrypted-2',
  ]);
  await window.sparBackupWrite('browser-directory', 'dir-encrypted-8', id);
  assert.equal(automatic().length, 7);
  // The key, .svlt files and other vaults' copies are never deleted.
  assert.ok(untouched.every((name) => files.get(name) === 'mine'));
});
