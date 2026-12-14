import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { isChunkLoadError, reloadOnceForChunkError } from './chunk-reload';

describe('isChunkLoadError', () => {
    it.each([
        new TypeError('Failed to fetch dynamically imported module: https://clpr.tv/assets/x.js'),
        new TypeError('Importing a module script failed.'),
        Object.assign(new Error('boom'), { name: 'ChunkLoadError' }),
        new Error('Loading chunk 12 failed.'),
    ])('recognises %s', error => {
        expect(isChunkLoadError(error)).toBe(true);
    });

    it('ignores other errors', () => {
        expect(isChunkLoadError(new Error('Cannot read properties of undefined'))).toBe(false);
        expect(isChunkLoadError(null)).toBe(false);
        expect(isChunkLoadError('Failed to fetch dynamically imported module')).toBe(false);
    });
});

describe('reloadOnceForChunkError', () => {
    const reload = vi.fn();
    const chunkError = new TypeError('Failed to fetch dynamically imported module: /assets/x.js');

    beforeEach(() => {
        window.sessionStorage.clear();
        reload.mockReset();
        vi.stubGlobal('location', { ...window.location, reload });
    });

    afterEach(() => {
        vi.unstubAllGlobals();
    });

    it('reloads once and then stops inside the guard window', () => {
        expect(reloadOnceForChunkError(chunkError, 1_000)).toBe(true);
        expect(reloadOnceForChunkError(chunkError, 5_000)).toBe(false);
        expect(reload).toHaveBeenCalledTimes(1);
    });

    it('allows another reload after the window', () => {
        reloadOnceForChunkError(chunkError, 1_000);
        expect(reloadOnceForChunkError(chunkError, 70_000)).toBe(true);
        expect(reload).toHaveBeenCalledTimes(2);
    });

    it('does not reload for other errors', () => {
        expect(reloadOnceForChunkError(new Error('nope'))).toBe(false);
        expect(reload).not.toHaveBeenCalled();
    });
});
