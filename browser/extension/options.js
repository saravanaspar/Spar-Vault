'use strict';
const field = id => document.querySelector('#' + id);
const show = (text, error = false) => {
  field('status').textContent = text;
  field('status').classList.toggle('error', error);
};
const showMode = () => { field('web').hidden = field('mode').value !== 'web'; };

field('id').textContent = chrome.runtime.id;
field('mode').onchange = () => { showMode(); show(''); };
chrome.storage.local.get({mode: 'native', vaultUrl: ''}).then(saved => {
  field('mode').value = saved.mode;
  field('url').value = saved.vaultUrl;
  showMode();
});

const vaultPattern = text => {
  let url;
  try { url = new URL(text); } catch (_) { throw Error('Enter the full address, starting with https://'); }
  const local = url.protocol === 'http:' && ['localhost', '127.0.0.1'].includes(url.hostname);
  if (url.username || url.password || (url.protocol !== 'https:' && !local)) {
    throw Error('Use an https:// address, or localhost for a build on this computer.');
  }
  return `${url.protocol}//${url.hostname}/*`;
};

field('save').onclick = async () => {
  try {
    const mode = field('mode').value, vaultUrl = field('url').value.trim();
    // Keep access to the current vault address only.
    let wanted;
    if (mode === 'web') {
      wanted = vaultPattern(vaultUrl);
      if (!await chrome.permissions.request({origins: [wanted]})) {
        throw Error('Access to that address was not allowed, so nothing was saved.');
      }
    }
    const granted = (await chrome.permissions.getAll()).origins || [];
    const stale = granted.filter(origin => origin !== wanted);
    if (stale.length) await chrome.permissions.remove({origins: stale});
    await chrome.storage.local.set({mode, vaultUrl});
    show('Saved. Keep your vault unlocked while you use autofill.');
  } catch (error) {
    show(error.message, true);
  }
};
