/**
 * Utility functions for handling API errors consistently across the application
 */

/**
 * Safely extracts a displayable error message from an API error response.
 * Always returns a string, so the result is safe to render as a React child.
 * Handles string errors, `{ error: string }`, `{ error: { message } }`,
 * `{ message }` bodies and plain Error objects.
 * @param error - The error object from an API call
 * @param fallbackMessage - Default message if error message cannot be extracted
 * @returns A user-friendly error message
 */
export function getErrorMessage(error: unknown, fallbackMessage: string = 'An unexpected error occurred'): string {
  if (typeof error === 'string') {
    return error || fallbackMessage;
  }
  if (typeof error !== 'object' || error === null) {
    return fallbackMessage;
  }

  // HTTP errors: prefer the server's message; the transport message
  // ("Request failed with status code 500") is not useful to people.
  if ('response' in error) {
    const data = (error as { response?: { data?: unknown } }).response?.data;
    return messageFromBody(data) || fallbackMessage;
  }

  const message = (error as { message?: unknown }).message;
  return typeof message === 'string' && message ? message : fallbackMessage;
}

function messageFromBody(data: unknown): string | undefined {
  if (typeof data !== 'object' || data === null) {
    return undefined;
  }
  const { error, message } = data as { error?: unknown; message?: unknown };
  if (typeof error === 'string' && error) {
    return error;
  }
  if (typeof error === 'object' && error !== null) {
    const nested = (error as { message?: unknown }).message;
    if (typeof nested === 'string' && nested) {
      return nested;
    }
  }
  return typeof message === 'string' && message ? message : undefined;
}

/**
 * Returns the HTTP status of a failed API request, when the error carries one.
 */
export function getHttpStatus(error: unknown): number | undefined {
  if (typeof error !== 'object' || error === null || !('response' in error)) {
    return undefined;
  }
  const status = (error as { response?: { status?: unknown } }).response?.status;
  return typeof status === 'number' ? status : undefined;
}

/** True when the API reported that the requested resource does not exist. */
export function isNotFoundError(error: unknown): boolean {
  return getHttpStatus(error) === 404;
}

/**
 * True when repeating the same request could succeed: network failures,
 * timeouts and 5xx responses. Other client errors (400, 404, ...) repeat
 * identically. A 429 is handled separately, see shouldRetryQuery.
 */
export function isRetryableError(error: unknown): boolean {
  const status = getHttpStatus(error);
  return status === undefined || status === 408 || status >= 500;
}

/**
 * Default React Query retry policy: one retry for retryable errors, and one
 * for a 429 (rate limited), which getRetryDelay spaces by Retry-After.
 */
export function shouldRetryQuery(failureCount: number, error: unknown): boolean {
  return failureCount < 1 && (isRetryableError(error) || getHttpStatus(error) === 429);
}

const DEFAULT_RATE_LIMIT_DELAY_MS = 2000;
const MAX_RATE_LIMIT_DELAY_MS = 10_000;
const MAX_JITTER_MS = 500;

function readRetryAfterHeader(error: unknown): string | undefined {
  const headers = (error as { response?: { headers?: unknown } } | null)?.response?.headers;
  if (typeof headers !== 'object' || headers === null) {
    return undefined;
  }
  const bag = headers as { get?: (name: string) => unknown } & Record<string, unknown>;
  const value = typeof bag.get === 'function' ? bag.get('retry-after') : bag['retry-after'] ?? bag['Retry-After'];
  return typeof value === 'string' || typeof value === 'number' ? String(value) : undefined;
}

/** Retry-After as milliseconds (seconds or an HTTP date), or undefined. */
export function parseRetryAfterMs(value: string | undefined, now: number = Date.now()): number | undefined {
  const trimmed = value?.trim();
  if (!trimmed) {
    return undefined;
  }
  if (/^\d+(\.\d+)?$/.test(trimmed)) {
    return Number(trimmed) * 1000;
  }
  const date = Date.parse(trimmed);
  return Number.isNaN(date) ? undefined : Math.max(0, date - now);
}

/**
 * React Query retry delay. A 429 waits for Retry-After (default 2 s, at most
 * 10 s) plus up to half a second of jitter; other errors use the library's
 * exponential back-off.
 */
export function getRetryDelay(failureCount: number, error: unknown, random: () => number = Math.random): number {
  if (getHttpStatus(error) !== 429) {
    return Math.min(1000 * 2 ** failureCount, 30_000);
  }
  const requested = parseRetryAfterMs(readRetryAfterHeader(error)) ?? DEFAULT_RATE_LIMIT_DELAY_MS;
  return Math.min(requested, MAX_RATE_LIMIT_DELAY_MS) + Math.floor(random() * MAX_JITTER_MS);
}

/**
 * Formats an error for logging purposes
 * @param error - The error to format
 * @returns A formatted error string
 */
export function formatErrorForLogging(error: unknown): string {
  if (error instanceof Error) {
    return `${error.name}: ${error.message}\n${error.stack || ''}`;
  }
  
  try {
    return JSON.stringify(error, null, 2);
  } catch {
    return String(error);
  }
}
