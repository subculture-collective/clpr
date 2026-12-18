// Service Worker for the clpr PWA
// Provides offline shell caching for static assets only
// Does NOT cache authenticated or sensitive API data

// Bump when precached files or the cache policy changes.
const CACHE_NAME = 'clpr-v6';
const OFFLINE_URL = '/offline.html';

// Static assets to cache for offline shell
const STATIC_ASSETS = [
  OFFLINE_URL,
  '/manifest.json',
  '/icons/icon-192x192.png',
  '/icons/icon-512x512.png',
];

// Install event - cache static assets
self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => cache.addAll(STATIC_ASSETS.map(url =>
      new Request(url, { credentials: 'same-origin', cache: 'reload' })
    )))
  );
  // Updates wait for the page to request activation via SKIP_WAITING.
  // The first installation activates normally without forcing a page reload.
});

// Activate event - clean up old CLPR caches before taking control
self.addEventListener('activate', (event) => {
  event.waitUntil(caches.keys().then((cacheNames) => Promise.all(
    cacheNames.filter((name) => /^clpr-v\d+$/.test(name) && name !== CACHE_NAME)
      .map((name) => caches.delete(name))
  )).then(() => self.clients.claim()));
});

// Fetch event - serve cached assets, but never cache API data
self.addEventListener('fetch', (event) => {
  const { request } = event;
  const url = new URL(request.url);

  // Leave cross-origin requests (Twitch thumbnails, avatars, embeds) to the
  // browser. A fetch() from the worker is checked against connect-src, which
  // does not list image CDNs, so re-fetching them here fails every time.
  if (url.origin !== self.location.origin) {
    return;
  }

  // Leave API, auth and non-GET requests to the browser. Proxying them through
  // respondWith() never cached anything, but it made every API call appear
  // twice in DevTools and added a hop to each request.
  if (
    url.pathname.startsWith('/api/') ||
    url.pathname.startsWith('/auth/') ||
    request.method !== 'GET' ||
    request.headers.get('Authorization') ||
    request.headers.get('Cookie')
  ) {
    return;
  }

  const navigation = request.mode === 'navigate';
  const staticAsset = STATIC_ASSETS.includes(url.pathname) || url.pathname.startsWith('/assets/');
  if (!navigation && !staticAsset) return;

  // Fetch release HTML from the network and use the standalone page offline.
  // Old SPA documents may reference assets removed by a deploy or rollback.
  event.respondWith(fetch(request).then((response) => {
    const cacheControl = response.headers.get('Cache-Control') || '';
    if (!navigation && response.status === 200 &&
        !/(?:^|,)\s*(?:no-store|no-cache|private)\b/i.test(cacheControl)) {
      const copy = response.clone();
      event.waitUntil(caches.open(CACHE_NAME).then((cache) => cache.put(request, copy)).catch((err) => {
        console.error('[SW] Failed to cache response for', request.url, err);
      }));
    }
    return response;
  }, async () => {
    const cached = await caches.match(navigation ? OFFLINE_URL : request, { cacheName: CACHE_NAME });
    return cached ?? new Response('Offline', { status: 503 });
  }));
});

// Handle messages from the main app
self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    self.skipWaiting();
  }
});
