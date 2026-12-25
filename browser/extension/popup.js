'use strict';
const status = document.querySelector('#status');
const fill = document.querySelector('#fill');
const show = (text, error = false) => {
  status.textContent = text;
  status.classList.toggle('error', error);
};

document.querySelector('#options').onclick = () => chrome.runtime.openOptionsPage();
fill.onclick = async () => {
  fill.disabled = true;
  show('Approve the request in Spar Vault…');
  try {
    const reply = await chrome.runtime.sendMessage({type: 'request-fill'});
    if (reply?.ok) show('Filled. Submit the form yourself.');
    else show(reply?.error || 'The request failed.', true);
  } catch (_) {
    show('Spar Vault did not answer. Check Options.', true);
  }
  fill.disabled = false;
};
