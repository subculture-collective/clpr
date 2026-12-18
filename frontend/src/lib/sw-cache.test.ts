import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { runInNewContext } from 'node:vm';
import { describe, expect, it, vi } from 'vitest';

const origin = 'https://clpr.test';
const source = readFileSync(resolve(__dirname, '../../public/sw.js'), 'utf8');

function worker() {
  const listeners = new Map<string, (event: unknown) => void>();
  const entries = new Map([[`${origin}/offline.html`, new Response('Offline page')]]);
  const key = (request: Request | string) => typeof request === 'string' ? new URL(request, origin).href : request.url;
  const cache = {
    match: async (request: Request | string) => entries.get(key(request))?.clone(),
    put: async (request: Request, response: Response) => { entries.set(key(request), response); },
  };
  const fetch = vi.fn<() => Promise<Response>>();
  const deleteCache = vi.fn(async () => true);
  const claim = vi.fn(async () => undefined);

  runInNewContext(source, {
    self: {
      location: { origin },
      addEventListener: (event: string, listener: (event: unknown) => void) => listeners.set(event, listener),
      clients: { claim },
    },
    caches: {
      open: async () => cache,
      match: cache.match,
      keys: async () => ['clpr-v5', 'clpr-v6', 'unrelated-cache'],
      delete: deleteCache,
    },
    fetch, URL, Response, console,
  });

  function dispatch(type: string, request?: Pick<Request, 'url' | 'method' | 'headers' | 'mode'>) {
    let response: Promise<Response> | undefined;
    const lifetime: Promise<unknown>[] = [];
    listeners.get(type)?.({
      request,
      respondWith: (result: Promise<Response>) => { response = result; },
      waitUntil: (result: Promise<unknown>) => lifetime.push(result),
    });
    return { response, lifetime };
  }

  return {
    fetch, deleteCache, claim, dispatch,
    async request(path: string, mode: RequestMode = 'cors') {
      const { response, lifetime } = dispatch('fetch', {
        url: new URL(path, origin).href, mode, method: 'GET', headers: new Headers(),
      });
      const result = await response;
      await Promise.all(lifetime);
      return result;
    },
  };
}

describe('service worker cache', () => {
  it.each(['/build-info.json', '/analytics-config.js', '/api/v1/feeds/clips', '/auth/callback'])(
    'leaves %s fetches to the browser',
    async (path) => {
      const sw = worker();
      sw.fetch.mockResolvedValue(new Response('Live response', { headers: { 'Cache-Control': 'no-store' } }));
      expect(await sw.request(path)).toBeUndefined();
      expect(sw.fetch).not.toHaveBeenCalled();
    },
  );

  it('shows the offline page after a network failure even if the route was visited online', async () => {
    const sw = worker();
    sw.fetch.mockResolvedValueOnce(new Response('<script src="/assets/app-old.js"></script>', {
      headers: { 'Cache-Control': 'no-cache' },
    })).mockRejectedValue(new Error('Network unavailable'));
    expect(await (await sw.request('/submit', 'navigate'))?.text()).toContain('app-old.js');
    expect(await (await sw.request('/submit', 'navigate'))?.text()).toBe('Offline page');
  });

  it.each(['no-store', 'max-age=0, no-cache', 'private'])(
    'honors %s on a static asset',
    async (cacheControl) => {
      const sw = worker();
      sw.fetch.mockResolvedValueOnce(new Response('Live response', { headers: { 'Cache-Control': cacheControl } }))
        .mockRejectedValue(new Error('Network unavailable'));
      expect(await (await sw.request('/assets/app-A1B2C3D4.js'))?.text()).toBe('Live response');
      expect((await sw.request('/assets/app-A1B2C3D4.js'))?.status).toBe(503);
    },
  );

  it('can serve a cached public asset after a network failure', async () => {
    const sw = worker();
    sw.fetch.mockResolvedValueOnce(new Response('Asset bytes', {
      headers: { 'Cache-Control': 'public, max-age=31536000, immutable' },
    })).mockRejectedValue(new Error('Network unavailable'));
    const path = '/assets/app-A1B2C3D4.js';
    expect(await (await sw.request(path))?.text()).toBe('Asset bytes');
    expect(await (await sw.request(path))?.text()).toBe('Asset bytes');
  });

  it('clears only obsolete CLPR caches before claiming pages', async () => {
    const sw = worker();
    await Promise.all(sw.dispatch('activate').lifetime);
    expect(sw.deleteCache).toHaveBeenCalledExactlyOnceWith('clpr-v5');
    expect(sw.claim).toHaveBeenCalledTimes(1);
    expect(sw.deleteCache).toHaveBeenCalledBefore(sw.claim);
  });
});
