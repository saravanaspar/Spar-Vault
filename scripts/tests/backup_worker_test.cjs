'use strict';
const assert = require('node:assert/strict');
const path = require('node:path');
const test = require('node:test');
const {pathToFileURL} = require('node:url');

const CODE = 'ABCDEFGHIJKLMNOPQRST', ID = 'a'.repeat(32), DAY = 86400000;
const load = () => import(pathToFileURL(path.join(__dirname, '../../hosting/worker.mjs')).href);
const snapshot = (revision, id = ID) => JSON.stringify({
  format: 'spar-vault-bundle', version: 2,
  vault: JSON.stringify({
    format: 'sable-vault', version: 1, cipher: 'AES-256-GCM', kdf: 'HKDF-SHA256', vaultId: id, revision,
    salt: 'c2FsdA==', nonce: Buffer.from('nonce' + revision).toString('base64'), ciphertext: 'eA==', tag: 'eA==',
  }),
  passwordUnlock: null,
});

function bucket() {
  const store = new Map();
  return {
    store,
    async list({prefix = ''}) {
      const objects = [...store].filter(([key]) => key.startsWith(prefix)).map(([key, value]) => ({key, size: value.bytes.byteLength, ...value.options}));
      return {objects, truncated: false};
    },
    async put(key, bytes, options) { store.set(key, {bytes, options}); },
    async get(key) { return store.has(key) ? {body: store.get(key).bytes} : null; },
    async delete(keys) { for (const key of keys) store.delete(key); },
  };
}

async function service() {
  const {default: worker, keep} = await load(), COPIES = bucket();
  const send = (method, target, {body, code = CODE} = {}) => worker.fetch(
    new Request('https://vault.example/backup/' + target, {method, body, headers: code ? {authorization: 'Bearer ' + code} : {}}),
    {COPIES, BACKUP_CODE: CODE});
  return {send, keep, store: COPIES.store};
}

test('nothing works without the right code, or when none is configured', async () => {
  const {send, store} = await service();
  for (const code of ['', 'WRONGWRONGWRONGWRONG', CODE.toLowerCase()]) {
    for (const [method, target, body] of [['GET', ''], ['PUT', ID, snapshot(1)], ['DELETE', ID]]) {
      assert.equal((await send(method, target, {body, code})).status, 401);
    }
  }
  const {default: worker} = await load();
  const open = new Request('https://vault.example/backup/', {headers: {authorization: 'Bearer '}});
  assert.equal((await worker.fetch(open, {})).status, 401);
  assert.equal(store.size, 0);
});

test('a copy can be saved, listed and read back unchanged', async () => {
  const {send} = await service();
  assert.equal((await send('PUT', ID, {body: snapshot(1)})).status, 200);
  const {copies} = await (await send('GET', '')).json();
  assert.equal(copies.length, 1);
  assert.equal(copies[0].size, snapshot(1).length);
  assert.equal(copies[0].nonce, JSON.parse(JSON.parse(snapshot(1)).vault).nonce);
  const read = await send('GET', copies[0].name);
  assert.equal(await read.text(), snapshot(1));
  assert.equal(read.headers.get('cache-control'), 'no-store');
});

test('saving the same version again stores nothing', async () => {
  const {send, store} = await service();
  await send('PUT', ID, {body: snapshot(1)});
  await send('PUT', ID, {body: snapshot(1)});
  assert.equal(store.size, 1);
});

test('only encrypted copies of the named vault are accepted', async () => {
  const {send, store} = await service();
  for (const body of ['', 'hello', '{"password":"plain"}', snapshot(1, 'b'.repeat(32))]) {
    assert.equal((await send('PUT', ID, {body})).status, 400);
  }
  for (const target of ['../x', 'x', ID + '/../secret', ID + '/1.svlt']) {
    assert.equal((await send('GET', target)).status, 404);
  }
  assert.equal(store.size, 0);
});

test('years of daily changes stay small and keep recent history', async () => {
  const {keep} = await service(), now = Date.UTC(2026, 11, 25, 12);
  let names = [];
  for (let day = 800; day >= 0; day--) {
    for (let change = 0; change < 5; change++) {
      names = [`${ID}/${now - day * DAY + change * 1000}-1.svlt`, ...names];
      names = names.filter(name => keep(names).has(name));
      assert(names.length <= 13);
    }
  }
  const ages = names.map(name => Math.floor((now + 5000 - Number(name.split('/')[1].slice(0, 13))) / DAY));
  assert.deepEqual([...new Set(ages)].slice(0, 7), [0, 1, 2, 3, 4, 5, 6]);
  assert(ages.at(-1) >= 50, 'Keeps the end of earlier months');
});

test('time alone never removes the last copy', async () => {
  const {keep} = await service(), old = [ID + '/1000000000000-1.svlt'];
  assert(keep(old).has(old[0]));
});

test('removing older copies keeps the newest one and other vaults', async () => {
  const {send, store} = await service();
  for (const revision of [1, 2, 3]) await send('PUT', ID, {body: snapshot(revision)});
  await send('PUT', 'b'.repeat(32), {body: snapshot(9, 'b'.repeat(32))});
  await send('DELETE', ID);
  assert.deepEqual([...store.keys()].map(key => key.replace(/[0-9]{13}/, '')).sort(), [ID + '/-3.svlt', 'b'.repeat(32) + '/-9.svlt']);
});
