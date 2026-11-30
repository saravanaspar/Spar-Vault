const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../../web/spar_integrations.js'), 'utf8');

function createHarness() {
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

test('browser-storage keeps only the latest 7 backups and skips duplicates', async () => {
  const { window, copies } = createHarness();
  const id = 'a'.repeat(32);
  for (let i = 0; i < 9; i++) {
    await window.sparBackupWrite('browser-storage', `encrypted-${i}`, id);
  }
  const listed = JSON.parse(await window.sparBackupList(id));
  assert.equal(listed.length, 7);
  const values = await Promise.all(listed.map((k) => window.sparBackupRead(k)));
  assert.deepEqual(values, [
    'encrypted-8',
    'encrypted-7',
    'encrypted-6',
    'encrypted-5',
    'encrypted-4',
    'encrypted-3',
    'encrypted-2',
  ]);
  await window.sparBackupWrite('browser-storage', 'encrypted-8', id);
  const afterDup = JSON.parse(await window.sparBackupList(id));
  assert.equal(afterDup.length, 7);
  assert.equal(copies.size, 7);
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
  for (let i = 0; i < 9; i++) {
    await window.sparBackupWrite('browser-directory', `dir-encrypted-${i}`, id);
  }
  assert.equal(files.size, 7);
  const retainedValues = [...files.entries()]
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
  assert.equal(files.size, 7);
});
