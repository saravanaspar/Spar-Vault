{{flutter_js}}
{{flutter_build_config}}
const sparSplash = document.getElementById('spar-splash');
const sparStatus = document.getElementById('spar-status');
const sparSlow = setTimeout(() => {
  sparStatus.textContent = 'Still downloading. Only the first visit takes this long.';
}, 8000);
const sparFailed = () => {
  clearTimeout(sparSlow);
  sparSplash.classList.add('failed');
  sparStatus.textContent = 'Spar Vault could not load. Check your connection, then reload this page.';
};
// Flutter's loader does not report an app script that fails to download, so
// failed scripts and early errors are caught here until the first frame.
const sparEarlyError = event => {
  if (event.type === 'unhandledrejection' || event.target?.tagName === 'SCRIPT') sparFailed();
};
window.addEventListener('error', sparEarlyError, true);
window.addEventListener('unhandledrejection', sparEarlyError);
window.addEventListener('flutter-first-frame', () => {
  window.removeEventListener('error', sparEarlyError, true);
  window.removeEventListener('unhandledrejection', sparEarlyError);
  clearTimeout(sparSlow);
  sparSplash.remove();
  // Registered after the first frame so offline caching never slows startup.
  if ('serviceWorker' in navigator && window.isSecureContext) {
    navigator.serviceWorker.register('spar_offline.js').catch(() => {
      console.warn('Spar Vault: public offline asset cache unavailable.');
    });
  }
}, {once: true});
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: 'canvaskit/',
    fontFallbackBaseUrl: 'assets/fallback_fonts/',
    useColorEmoji: false
  }
}).catch(sparFailed);
