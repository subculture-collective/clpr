/**
 * Recovery from stale lazy chunks. After a deploy, hashed files from the
 * previous build are gone, so a dynamic import issued by an open tab fails.
 * Reloading fetches the new shell and its matching chunks.
 */

const RELOAD_KEY = 'clpr:chunk-reload-at';
// A second failure inside this window means the reload did not help, so the
// error is shown instead of reloading again.
const RELOAD_WINDOW_MS = 60_000;

const CHUNK_ERROR_PATTERN =
  /Failed to fetch dynamically imported module|Importing a module script failed|error loading dynamically imported module|Loading chunk [\w-]+ failed|Loading CSS chunk/i;

/** True when the error is a failed dynamic import or chunk load. */
export function isChunkLoadError(error: unknown): boolean {
  if (typeof error !== 'object' || error === null) {
    return false;
  }
  const { name, message } = error as { name?: unknown; message?: unknown };
  if (name === 'ChunkLoadError') {
    return true;
  }
  return typeof message === 'string' && CHUNK_ERROR_PATTERN.test(message);
}

/**
 * Reloads the page once for a chunk load error. Returns true when a reload was
 * started and false when the error is not a chunk error or a reload already
 * happened within the last minute (so it cannot loop).
 */
export function reloadOnceForChunkError(error: unknown, now: number = Date.now()): boolean {
  if (!isChunkLoadError(error)) {
    return false;
  }
  try {
    const last = Number(window.sessionStorage.getItem(RELOAD_KEY));
    if (Number.isFinite(last) && last > 0 && now - last < RELOAD_WINDOW_MS) {
      return false;
    }
    window.sessionStorage.setItem(RELOAD_KEY, String(now));
  } catch {
    // Storage unavailable: without a guard, reloading could loop.
    return false;
  }
  window.location.reload();
  return true;
}
