// Service worker mínimo: deixa o aplicativo ABRIR sem sinal (casca + arquivos versionados).
// Dados nunca são servidos do cache: a API do Supabase (outra origem) passa direto pela rede.
const CACHE = 'grid-casca-v1'

self.addEventListener('install', () => self.skipWaiting())
self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim()),
  )
})
self.addEventListener('fetch', (e) => {
  const req = e.request
  if (req.method !== 'GET') return
  const url = new URL(req.url)
  if (url.origin !== self.location.origin) return
  if (url.pathname.includes('/assets/')) {
    // Arquivos com hash no nome nunca mudam: cache primeiro.
    e.respondWith(caches.match(req).then((c) => c || fetch(req).then((r) => { if (r.ok) { const cp = r.clone(); caches.open(CACHE).then((x) => x.put(req, cp)) } return r })))
    return
  }
  // Página e manifesto: rede primeiro (pega versão nova), cache só se estiver sem sinal.
  e.respondWith(fetch(req).then((r) => { if (r.ok) { const cp = r.clone(); caches.open(CACHE).then((x) => x.put(req, cp)) } return r }).catch(() => caches.match(req).then((c) => c || caches.match('./'))))
})
