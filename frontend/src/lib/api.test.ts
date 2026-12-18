import type { AxiosError, AxiosResponse } from 'axios';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => {
    const client = Object.assign(vi.fn(), {
        post: vi.fn(),
        get: vi.fn(),
        interceptors: {
            request: { use: vi.fn() },
            response: { use: vi.fn() },
        },
    });
    return { client };
});

vi.mock('axios', () => ({
    default: { create: vi.fn(() => mocks.client) },
    AxiosError: class MockAxiosError extends Error {},
}));

const api = await import('./api');

type RejectionInterceptor = (error: AxiosError) => Promise<AxiosResponse>;

const getRejectionInterceptor = (): RejectionInterceptor => {
    const registration = mocks.client.interceptors.response.use.mock.calls[0];
    return registration[1] as RejectionInterceptor;
};

describe('API authentication refresh policy', () => {
    beforeEach(() => {
        mocks.client.mockReset();
        mocks.client.post.mockReset();
    });

    it('fetches a fresh CSRF token only on the next write after an outage', async () => {
        const error = {
            config: { method: 'post', url: '/submissions' },
            response: { status: 503, data: { code: 'csrf_temporarily_unavailable' } },
        } as AxiosError;
        await expect(getRejectionInterceptor()(error)).rejects.toBe(error);
        expect(mocks.client).not.toHaveBeenCalled();
        expect(mocks.client.get).not.toHaveBeenCalled();

        const receive = mocks.client.interceptors.response.use.mock.calls[0][0];
        const prepare = mocks.client.interceptors.request.use.mock.calls[0][0];
        mocks.client.get.mockImplementationOnce(async () => receive({
            headers: { 'x-csrf-token': 'fresh' },
        }));
        await prepare({ method: 'get', headers: {} });
        expect(mocks.client.get).not.toHaveBeenCalled();
        const next = await prepare({ method: 'post', headers: {} });
        expect(mocks.client.get).toHaveBeenCalledWith('/ping', { skipAuthRefresh: true });
        expect(next.headers['X-CSRF-Token']).toBe('fresh');
        expect(mocks.client).not.toHaveBeenCalled();
    });

    it('does not refresh an intentional anonymous probe', async () => {
        const error = {
            config: { url: '/auth/me', skipAuthRefresh: true },
            response: { status: 401 },
        } as AxiosError;

        await expect(getRejectionInterceptor()(error)).rejects.toBe(error);
        expect(mocks.client.post).not.toHaveBeenCalled();
    });

    it('restores an expired authenticated session after a 401', async () => {
        const refreshResponse = { status: 200 } as AxiosResponse;
        const retriedResponse = { status: 200, data: { ok: true } } as AxiosResponse;
        mocks.client.post.mockResolvedValue(refreshResponse);
        mocks.client.mockResolvedValue(retriedResponse);
        const config = { url: '/auth/me' };
        const error = {
            config,
            response: { status: 401 },
        } as AxiosError;

        await expect(getRejectionInterceptor()(error)).resolves.toBe(retriedResponse);
        expect(mocks.client.post).toHaveBeenCalledWith('/auth/refresh');
        expect(mocks.client).toHaveBeenCalledWith(
            expect.objectContaining({ url: '/auth/me', _retry: true }),
        );
    });

    it('fails closed when the refresh token is invalid', async () => {
        const refreshError = {
            config: { url: '/auth/refresh' },
            response: { status: 401 },
        } as AxiosError;
        mocks.client.post.mockRejectedValue(refreshError);
        const error = {
            config: { url: '/auth/me' },
            response: { status: 401 },
        } as AxiosError;

        await expect(getRejectionInterceptor()(error)).rejects.toBe(refreshError);
        expect(mocks.client.post).toHaveBeenCalledTimes(1);
        expect(mocks.client).not.toHaveBeenCalled();
    });

    it('does not start another refresh after an authenticated retry fails', async () => {
        const error = {
            config: { url: '/auth/me', _retry: true },
            response: { status: 401 },
        } as AxiosError;
        await expect(getRejectionInterceptor()(error)).rejects.toBe(error);
        expect(mocks.client.post).not.toHaveBeenCalled();
        expect(mocks.client).not.toHaveBeenCalled();
    });

    it('preserves network failures without attempting token refresh', async () => {
        const error = { config: { url: '/auth/me' } } as AxiosError;
        await expect(getRejectionInterceptor()(error)).rejects.toBe(error);
        expect(mocks.client.post).not.toHaveBeenCalled();
        expect(mocks.client).not.toHaveBeenCalled();
    });
});

describe('refreshSessionAcrossTabs', () => {
    beforeEach(() => {
        mocks.client.post.mockReset();
        vi.unstubAllGlobals();
    });

    it('runs the refresh inside the shared lock when Web Locks exist', async () => {
        const response = { status: 200 } as AxiosResponse;
        mocks.client.post.mockResolvedValue(response);
        const request = vi.fn(async (_name: string, cb: () => Promise<unknown>) => cb());
        vi.stubGlobal('navigator', { locks: { request } });

        await expect(api.refreshSessionAcrossTabs()).resolves.toBe(response);
        expect(request).toHaveBeenCalledWith('clpr-auth-refresh', expect.any(Function));
        expect(mocks.client.post).toHaveBeenCalledWith('/auth/refresh');
    });

    it('serializes concurrent refreshes through the lock', async () => {
        let held = Promise.resolve();
        const order: string[] = [];
        const request = (_name: string, cb: () => Promise<unknown>) => {
            const run = held.then(cb);
            held = run.then(() => undefined, () => undefined);
            return run;
        };
        vi.stubGlobal('navigator', { locks: { request } });
        mocks.client.post.mockImplementation(async () => {
            order.push('start');
            await new Promise((r) => setTimeout(r, 5));
            order.push('end');
            return { status: 200 };
        });

        await Promise.all([api.refreshSessionAcrossTabs(), api.refreshSessionAcrossTabs()]);
        expect(order).toEqual(['start', 'end', 'start', 'end']);
    });

    it('falls back to a plain refresh without Web Locks', async () => {
        const response = { status: 200 } as AxiosResponse;
        mocks.client.post.mockResolvedValue(response);
        vi.stubGlobal('navigator', {});

        await expect(api.refreshSessionAcrossTabs()).resolves.toBe(response);
        expect(mocks.client.post).toHaveBeenCalledTimes(1);
    });
});
