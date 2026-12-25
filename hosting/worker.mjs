// Cloud copies for a self-hosted web vault, on Cloudflare Workers and R2.
// It only ever sees encrypted snapshots. The BACKUP_CODE secret decides who may
// use it; the vault's own key or password is never sent here.
const MAX_BYTES = 33554432;
const VAULT = /^[a-f0-9]{32}$/;
const COPY = /^[a-f0-9]{32}\/[0-9]{13}-[0-9]{1,16}\.svlt$/;
const SNAPSHOT = /^\{"format":"spar-vault-bundle","version":2,"vault":"\{\\"format\\":\\"sable-vault\\",[^{}]{0,200}?\\"vaultId\\":\\"([a-f0-9]{32})\\",\\"revision\\":([0-9]{1,16}),[^{}]{0,200}?\\"nonce\\":\\"([A-Za-z0-9+/=]{8,40})\\"/;

const reply = (status, body) => new Response(JSON.stringify(body), {
  status,
  headers: {
    'content-type': 'application/json', 'cache-control': 'no-store',
    'x-content-type-options': 'nosniff', 'cross-origin-resource-policy': 'same-origin',
  },
});

const digest = async text => new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)));
const allowed = async (request, code) => {
  if (!/^[A-Z2-7]{20}$/.test(code || '')) return false;
  const [given, wanted] = await Promise.all([digest(request.headers.get('authorization') || ''), digest('Bearer ' + code)]);
  let difference = 0;
  for (let i = 0; i < wanted.length; i++) difference |= given[i] ^ wanted[i];
  return difference === 0;
};

/** Newest three copies, plus the newest of the last 7 days and 3 months that have any. */
export const keep = names => {
  const kept = new Set(names.slice(0, 3));
  for (const [length, limit] of [[10, 7], [7, 3]]) {
    const periods = new Set();
    for (const name of names) {
      const period = new Date(Number(name.split('/')[1].slice(0, 13))).toISOString().slice(0, length);
      if (periods.has(period)) continue;
      if (periods.size === limit) break;
      periods.add(period);
      kept.add(name);
    }
  }
  return kept;
};

const copies = async (bucket, prefix) => {
  const found = [];
  let cursor;
  do {
    const page = await bucket.list({prefix, cursor, include: ['customMetadata']});
    found.push(...page.objects.filter(object => COPY.test(object.key)));
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
  return found.sort((a, b) => a.key.split('/')[1] < b.key.split('/')[1] ? 1 : -1);
};

const save = async (request, bucket, vault) => {
  if (Number(request.headers.get('content-length')) > MAX_BYTES) return reply(413, {error: 'too large'});
  const bytes = await request.arrayBuffer();
  if (bytes.byteLength > MAX_BYTES) return reply(413, {error: 'too large'});
  const head = SNAPSHOT.exec(new TextDecoder().decode(bytes.slice(0, 2048)));
  if (head?.[1] !== vault) return reply(400, {error: 'not an encrypted copy of this vault'});
  const [, , revision, nonce] = head;
  const before = await copies(bucket, vault + '/');
  if (before[0]?.customMetadata?.nonce === nonce) return reply(200, {copies: before.length});
  // Names sort by time, also when two devices save in the same millisecond.
  const time = Math.max(Date.now(), before[0] ? Number(before[0].key.split('/')[1].slice(0, 13)) + 1 : 0);
  const name = `${vault}/${time}-${revision}.svlt`;
  await bucket.put(name, bytes, {customMetadata: {nonce}});
  const names = [name, ...before.map(object => object.key)], kept = keep(names);
  const old = names.filter(item => !kept.has(item));
  if (old.length) await bucket.delete(old);
  return reply(200, {copies: kept.size});
};

export default {
  async fetch(request, env) {
    if (!await allowed(request, env.BACKUP_CODE)) return reply(401, {error: 'wrong backup code'});
    const path = new URL(request.url).pathname.replace(/^\/backup\//, '');
    if (request.method === 'GET' && path === '') {
      // The nonce tells an app whether it already has a version, without a download.
      return reply(200, {copies: (await copies(env.COPIES)).map(({key, size, customMetadata}) => ({name: key, size, nonce: customMetadata?.nonce}))});
    }
    if (request.method === 'GET' && COPY.test(path)) {
      const object = await env.COPIES.get(path);
      if (!object) return reply(404, {error: 'no such copy'});
      const response = reply(200, {});
      return new Response(object.body, {headers: response.headers});
    }
    if (request.method === 'PUT' && VAULT.test(path)) return save(request, env.COPIES, path);
    if (request.method === 'DELETE' && VAULT.test(path)) {
      // The newest copy stays, so there is never a moment without one.
      const old = (await copies(env.COPIES, path + '/')).slice(1).map(object => object.key);
      if (old.length) await env.COPIES.delete(old);
      return reply(200, {copies: 1});
    }
    return reply(404, {error: 'not found'});
  },
};
