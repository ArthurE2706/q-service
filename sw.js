// InfraLink – meldingen zonder cache.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('push', e => {
  let message = {};
  try { message = e.data.json(); } catch {}
  const id = /^\d+$/.test(message.id) ? message.id : '';
  e.waitUntil(self.registration.showNotification('InfraLink', {
    body: message.title || 'Bekijk je inbox', icon: '/icon.svg',
    tag: 'il-' + (message.job || Date.now()), data: { id }
  }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const id = e.notification.data?.id || '';
  e.waitUntil((async () => {
    const tabs = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const tab = tabs.find(t => new URL(t.url).pathname === '/');
    if (tab) {
      tab.postMessage({type:'il-notice',id});
      return tab.focus();
    }
    return self.clients.openWindow('/?ilNotice=' + encodeURIComponent(id));
  })());
});
