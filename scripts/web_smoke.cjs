/* Real Chrome checks with synthetic secrets in disposable browser profiles.
   Usage: SPAR_START_SERVER=1 node scripts/web_smoke.cjs http://127.0.0.1:8081 */
'use strict';
const assert = require('assert/strict');
const {spawn} = require('child_process');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const {pathToFileURL} = require('url');
const {chromium} = require('playwright');

const url = new URL(process.argv[2] || 'http://127.0.0.1:8081').href;
const origin = new URL(url).origin;
const PASSWORD = 'synthetic amber walnut telescope 392';
const LOGIN = {
  title: 'Synthetic browser login', username: 'test@example.invalid',
  password: 'SYNTHETIC_password_for_test_only!', seed: 'JBSWY3DPEHPK3PXP',
};

// An independent RFC 6238 implementation to compare the app's codes with.
const totp = (seed, time) => {
  const bits = [...seed].map(c => 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c).toString(2).padStart(5, '0')).join('');
  const key = Buffer.from(bits.match(/.{8}/g).map(byte => parseInt(byte, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(time / 30000)));
  const hash = crypto.createHmac('sha1', key).update(counter).digest(), offset = hash[19] & 15;
  return String((hash.readUInt32BE(offset) & 0x7fffffff) % 1e6).padStart(6, '0');
};

/** The real cloud copy worker, with its storage in memory. */
const cloud = async () => {
  const {default: worker} = await import(pathToFileURL(path.join(__dirname, '../hosting/worker.mjs')).href);
  const files = new Map(), code = 'SYNTHETICCODEFORTEST';
  const COPIES = {
    list: async ({prefix = ''}) => ({truncated: false, objects: [...files].filter(([key]) => key.startsWith(prefix))
      .map(([key, value]) => ({key, size: value.bytes.byteLength, customMetadata: value.customMetadata}))}),
    put: async (key, bytes, {customMetadata}) => { files.set(key, {bytes, customMetadata}); },
    get: async key => files.has(key) ? {body: files.get(key).bytes} : null,
    delete: async keys => { keys.forEach(key => files.delete(key)); },
  };
  return {
    code,
    texts: () => [...files.values()].map(value => Buffer.from(value.bytes).toString()),
    async attach(context) {
      await context.route('**/host.json', route => route.fulfill({json: {cloudBackup: true}}));
      await context.route('**/backup/**', async route => {
        const request = route.request();
        const response = await worker.fetch(new Request(request.url(), {
          method: request.method(), headers: {authorization: request.headers().authorization}, body: request.postDataBuffer() ?? undefined,
        }), {COPIES, BACKUP_CODE: code});
        await route.fulfill({status: response.status, headers: Object.fromEntries(response.headers), body: Buffer.from(await response.arrayBuffer())});
      });
    },
  };
};

/** Page helpers that work through the app's accessibility tree. */
const drive = page => {
  const button = name => page.getByRole('button', {name, exact: typeof name === 'string'});
  const dialog = () => page.getByRole('alertdialog').or(page.getByRole('dialog')).last();
  const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));
  const enter = async (label, value) => {
    await page.getByLabel(label, {exact: true}).click();
    await frames();
    await page.keyboard.press('Control+A');
    await page.keyboard.insertText(value);
    await frames();
  };
  const vaultOpen = () => page.getByRole('heading', {name: 'Your vault', exact: true}).waitFor();
  return {
    page, button, dialog, enter, frames, vaultOpen,
    async semantics() {
      const placeholder = page.locator('flt-semantics-placeholder');
      await placeholder.waitFor({state: 'attached'});
      await placeholder.evaluate(element => element.click());
      await page.locator('flt-semantics-host [role=button]').first().waitFor();
    },
    open: section => button(new RegExp('^' + section + '\\s+Tab')).click(),
    lock: () => button('Lock vault (Ctrl+L)').click(),
    async unlock(value, label = 'Unlock password') {
      await enter(label, value);
      await button('Unlock vault').click();
      await vaultOpen();
    },
    async chooseBackup(action, name, text) {
      const chooser = page.waitForEvent('filechooser');
      await button(action).click();
      await (await chooser).setFiles({name, mimeType: 'application/octet-stream', buffer: Buffer.from(text)});
      await button('Unlock backup').waitFor();
    },
    stored: () => page.evaluate(() => new Promise((resolve, reject) => {
      const request = indexedDB.open('sable-vault-v1', 1);
      request.onerror = () => reject(Error('storage'));
      request.onsuccess = () => {
        const read = request.result.transaction('vault').objectStore('vault').get('snapshot');
        read.onsuccess = () => { resolve(read.result); request.result.close(); };
        read.onerror = () => reject(Error('read'));
      };
    })),
  };
};

const until = async (check, what) => {
  for (let tries = 0; !await check(); tries++) {
    assert(tries < 100, what);
    await new Promise(done => setTimeout(done, 100));
  }
};

const main = async () => {
  let server;
  if (process.env.SPAR_START_SERVER === '1') {
    server = spawn('python3', ['scripts/serve_web.py', 'build/web', '--port', new URL(url).port]);
    await new Promise((resolve, reject) => { server.stdout.once('data', resolve); server.once('error', reject); });
  }
  const browser = await chromium.launch({headless: true, executablePath: process.env.SPAR_BROWSER_PATH, args: ['--no-sandbox']});
  const problems = [];
  const newVault = async service => {
    // Requests that pass a service worker cannot be answered by the test.
    const context = await browser.newContext({viewport: {width: 1280, height: 1400}, acceptDownloads: true, serviceWorkers: service ? 'block' : 'allow'});
    await service?.attach(context);
    await context.grantPermissions(['clipboard-read', 'clipboard-write'], {origin});
    // Headless Chrome cannot answer a folder picker, so keys are downloaded.
    await context.addInitScript(() => { window.showDirectoryPicker = undefined; });
    const page = await context.newPage();
    page.setDefaultTimeout(30000);
    page.on('pageerror', error => problems.push('page error: ' + error.message));
    page.on('console', message => { if (message.text().includes('Spar Vault:')) problems.push(message.text()); });
    page.on('request', request => {
      if (request.url().startsWith('http') && new URL(request.url()).origin !== origin) problems.push('external: ' + request.url());
    });
    page.on('response', response => { if (response.status() >= 400) problems.push(response.status() + ' ' + response.url()); });
    await page.goto(url);
    const app = drive(page);
    await app.semantics();
    return {context, ...app};
  };
  const clipboard = page => page.evaluate(() => navigator.clipboard.readText());

  try {
    const app = await newVault(), {page, button, enter} = app;
    assert.equal(await page.title(), 'Spar Vault');
    assert.equal(await page.locator('#spar-splash').count(), 0, 'Loading screen removed');

    await button('Create a new vault').click();
    await button('Copy key').waitFor();
    const key = (await page.locator('body').innerText()).match(/\b(?:[A-F0-9]{8} ){7}[A-F0-9]{8}\b/)?.[0];
    assert(key, 'Enrollment key shown');
    await button('Copy key').click();
    await app.frames();
    assert.equal(await clipboard(page), key);
    await button('Save key file').click();
    const [download] = await Promise.all([page.waitForEvent('download'), app.dialog().getByRole('button', {name: 'Continue', exact: true}).click()]);
    assert.equal(fs.readFileSync(await download.path(), 'utf8').trim(), key);
    await download.delete();
    await enter('Re-enter the secure key', key);
    await page.getByRole('checkbox').click();
    await page.getByRole('switch').click();
    await enter('Unlock password (15+ characters)', PASSWORD);
    await enter('Repeat the password', PASSWORD + ' typo');
    await button('Create encrypted vault').click();
    await page.getByText('The passwords don’t match.').first().waitFor();
    assert.equal(await app.stored(), undefined, 'No vault from mismatched passwords');
    await enter('Repeat the password', PASSWORD);
    await button('Create encrypted vault').click();
    await app.vaultOpen();
    console.log('PASS setup: key copy and save, password confirmation');

    await button('Add login').click();
    await enter('Title', LOGIN.title);
    await enter('Email / username', LOGIN.username);
    await enter('Password', LOGIN.password);
    await enter('Website', 'example.test');
    await page.keyboard.press('Escape');
    await button('Keep editing').click();
    await page.getByRole('tab', {name: '2FA'}).click();
    await enter('Setup key or otpauth link', LOGIN.seed);
    await button('Save item').click();
    const item = button(new RegExp('^' + LOGIN.title));
    await item.click();
    for (const [label, value] of [['Username', LOGIN.username], ['Website', 'https://example.test'], ['password', LOGIN.password]]) {
      await button('Copy ' + label).last().click();
      await page.waitForFunction(async expected => (await navigator.clipboard.readText()) === expected, value);
    }
    await button('Close').click();
    console.log('PASS add login: Escape keeps edits, https:// added, details copy');

    await app.open('Codes');
    await button('Copy authenticator code').waitFor();
    const before = Date.now();
    await button('Copy authenticator code').click();
    await page.waitForFunction(async () => /^\d{6}$/.test(await navigator.clipboard.readText()));
    const code = await clipboard(page);
    assert([totp(LOGIN.seed, before), totp(LOGIN.seed, Date.now())].includes(code), 'Authenticator code is correct');
    console.log('PASS authenticator code matches an independent calculation');

    await app.open('Settings');
    await page.getByRole('switch', {name: /Allow confirmed autofill/}).click();
    await button('Enter extension ID').click();
    await enter('Extension ID', 'a'.repeat(32));
    await button('Save').click();
    await button('Change ID').waitFor();
    const bridge = page.evaluate(() => new Promise((resolve, reject) => {
      const nonce = 'b'.repeat(32), timer = setTimeout(() => reject(Error('Bridge timeout')), 15000);
      window.addEventListener('message', event => {
        if (event.source !== window || event.data?.source !== 'spar-vault-response' || event.data.nonce !== nonce) return;
        clearTimeout(timer);
        resolve(event.data);
      });
      window.postMessage({source: 'spar-vault-extension', extensionId: 'a'.repeat(32), type: 'fill', nonce, origin: 'https://example.test'}, location.origin);
    }));
    await page.getByText('Approve autofill').first().waitFor();
    await app.dialog().getByRole('button', {name: new RegExp('^' + LOGIN.title)}).click();
    const reply = await bridge;
    assert.deepEqual([reply.origin, reply.username, reply.password], ['https://example.test', LOGIN.username, LOGIN.password]);
    console.log('PASS autofill bridge: extension ID, nonce, exact origin and approval');

    await app.open('Vault');
    const backup = await app.stored();
    for (const secret of [key, PASSWORD, ...Object.values(LOGIN)]) assert(!backup.includes(secret), 'No plaintext in storage');
    await page.setViewportSize({width: 390, height: 844});
    await button('Add item').waitFor();
    await page.setViewportSize({width: 1280, height: 1400});
    console.log('PASS encrypted storage and phone layout');

    await app.lock();
    await enter('Unlock password', 'wrong password here 123');
    await button('Unlock vault').click();
    await page.getByText(/That password doesn’t open this vault/).first().waitFor();
    assert.equal(await app.stored(), backup);
    await app.unlock(PASSWORD);
    await app.lock();
    await button('Secure key').click();
    await app.unlock(key, 'Secure key');
    console.log('PASS unlock: wrong password refused, password, secure key');

    const other = await newVault();
    await other.chooseBackup('Restore a backup', 'synthetic.svlt', backup);
    await other.enter('Backup password', 'wrong password here 123');
    await other.button('Unlock backup').click();
    await other.page.getByText(/That password doesn’t open this backup/).first().waitFor();
    await other.enter('Backup password', PASSWORD);
    await other.button('Unlock backup').click();
    await other.vaultOpen();
    await other.button(new RegExp('^' + LOGIN.title)).waitFor();
    const restored = await other.stored(), vaultId = text => JSON.parse(JSON.parse(text).vault).vaultId;
    assert.notEqual(restored, backup);
    assert.equal(vaultId(restored), vaultId(backup));
    await other.lock();
    const damaged = JSON.parse(backup), inner = JSON.parse(damaged.vault), bytes = Buffer.from(inner.ciphertext, 'base64');
    bytes[0] ^= 1;
    inner.ciphertext = bytes.toString('base64');
    damaged.vault = JSON.stringify(inner);
    await other.chooseBackup('Restore a backup', 'damaged.svlt', JSON.stringify(damaged));
    await other.enter('Backup password', PASSWORD);
    await other.button('Unlock backup').click();
    await other.page.getByText(/That password doesn’t open this backup/).first().waitFor();
    assert.equal(await other.stored(), restored);
    await other.context.close();
    console.log('PASS restore: retry after a wrong password, damaged file changes nothing');

    const service = await cloud(), phone = await newVault(service);
    await phone.chooseBackup('Restore a backup', 'synthetic.svlt.json', backup);
    await phone.enter('Backup password', PASSWORD);
    await phone.button('Unlock backup').click();
    await phone.vaultOpen();
    await phone.open('Backups');
    await phone.button('Turn on').click();
    await phone.enter('Backup code', 'WRONG'.repeat(4));
    await phone.dialog().getByRole('button', {name: 'Turn on', exact: true}).click();
    await phone.page.getByText(/That code was not accepted/).first().waitFor();
    assert.match(problems.pop(), /^401 /);
    assert.deepEqual(service.texts(), []);
    await phone.enter('Backup code', 'synt hetic-codef ortest');
    await phone.dialog().getByRole('button', {name: 'Turn on', exact: true}).click();
    await phone.page.getByText('Sync and cloud backup are on.').first().waitFor();
    await until(async () => service.texts().at(-1) === await phone.stored(), 'The newest version is in the cloud');
    for (const text of service.texts()) {
      for (const secret of [key, PASSWORD, service.code, ...Object.values(LOGIN)]) assert(!text.includes(secret), 'Cloud copies are encrypted');
    }
    const fresh = await newVault(service);
    await fresh.button('Restore from the cloud').click();
    await fresh.enter('Backup code', service.code);
    await fresh.button('Show copies').click();
    await fresh.button(/ · .*KB/).first().click();
    await fresh.enter('Backup password', PASSWORD);
    await fresh.button('Unlock backup').click();
    await fresh.vaultOpen();
    await fresh.button(new RegExp('^' + LOGIN.title)).waitFor();
    const added = /^Synthetic second device/;
    await fresh.button('Add login').click();
    await fresh.enter('Title', 'Synthetic second device');
    await fresh.button('Save item').click();
    await phone.open('Vault');
    await phone.button(added).click({timeout: 45000});
    await phone.button('Delete item').click();
    await phone.dialog().getByRole('button', {name: 'Delete', exact: true}).click();
    await fresh.button(added).waitFor({state: 'detached', timeout: 45000});
    await phone.context.close();
    console.log('PASS sync: a new item and a deletion reach the other browser by themselves');
    await fresh.open('Backups');
    await fresh.button('Delete older copies').click();
    await fresh.dialog().getByRole('button', {name: 'Delete older copies', exact: true}).click();
    await fresh.page.getByText('Older cloud copies deleted.').first().waitFor();
    assert.equal(service.texts().length, 1);
    await fresh.context.close();
    console.log('PASS cloud: wrong code refused, encrypted copies, restore on a new device, cleanup');

    // The backup helper stores ciphertext only, keeps three copies, and reads them.
    const copies = await page.evaluate(async () => {
      await new Promise(done => { indexedDB.deleteDatabase('spar-backups-v1').onsuccess = done; });
      for (let i = 0; i < 9; i++) await window.sparBackupWrite('browser-storage', 'encrypted-test-' + i, 'a'.repeat(32));
      const names = JSON.parse(await window.sparBackupList('a'.repeat(32)));
      return {count: names.length, first: await window.sparBackupRead(names[0])};
    });
    assert.equal(copies.count, 3);
    assert(copies.first.startsWith('encrypted-test-'));

    await page.waitForFunction(() => navigator.serviceWorker.controller !== null);
    const cached = await page.evaluate(async () => {
      const names = (await caches.keys()).filter(name => name.startsWith('spar-static-'));
      const requests = await Promise.all(names.map(async name => (await caches.open(name)).keys()));
      return {names, urls: requests.flat().map(request => request.url)};
    });
    assert.equal(cached.names.length, 1);
    assert.notEqual(cached.names[0], 'spar-static-dev', 'Build was prepared for hosting');
    assert(cached.urls.every(item => item.startsWith(url) && !/\.(svlt|svx)$|\?/.test(item)), 'Only public files cached');
    await app.context.setOffline(true);
    await page.reload();
    await app.semantics();
    await app.unlock(PASSWORD);
    console.log('PASS browser copies and offline reload');

    assert.deepEqual(problems, []);
    console.log('PASS no external requests, missing files or browser errors');
  } finally {
    await browser.close();
    server?.kill();
  }
};

// Page contents are not logged, so a failure cannot leak a key or password.
main().catch(error => {
  console.error('Web check failed:', error.message.split('\n').slice(0, 4).join('\n'));
  process.exitCode = 1;
});
