import { describe, expect, it } from 'vitest';
import { getErrorMessage, getRetryDelay, isRetryableError, parseRetryAfterMs, shouldRetryQuery } from './error-utils';

const httpError = (status: number) => ({ response: { status } });

describe('query retry policy', () => {
    it.each([400, 401, 403, 404, 409])('does not retry a %i response', status => {
        expect(isRetryableError(httpError(status))).toBe(false);
        expect(shouldRetryQuery(0, httpError(status))).toBe(false);
    });

    it.each([408, 500, 502, 503])('retries a %i response once', status => {
        expect(shouldRetryQuery(0, httpError(status))).toBe(true);
        expect(shouldRetryQuery(1, httpError(status))).toBe(false);
    });

    it('retries a 429 once', () => {
        expect(isRetryableError(httpError(429))).toBe(false);
        expect(shouldRetryQuery(0, httpError(429))).toBe(true);
        expect(shouldRetryQuery(1, httpError(429))).toBe(false);
    });

    it('retries a network failure without a response once', () => {
        expect(shouldRetryQuery(0, new Error('Network Error'))).toBe(true);
        expect(shouldRetryQuery(1, new Error('Network Error'))).toBe(false);
    });
});

describe('getRetryDelay', () => {
    const rateLimited = (headers?: Record<string, string>) => ({ response: { status: 429, headers } });
    const noJitter = () => 0;

    it('waits for Retry-After seconds', () => {
        expect(getRetryDelay(0, rateLimited({ 'retry-after': '4' }), noJitter)).toBe(4000);
    });

    it('reads Retry-After from an axios-style headers object', () => {
        const headers = { get: (name: string) => (name === 'retry-after' ? '3' : undefined) };
        expect(getRetryDelay(0, { response: { status: 429, headers } }, noJitter)).toBe(3000);
    });

    it('defaults to 2 seconds and caps at 10 seconds', () => {
        expect(getRetryDelay(0, rateLimited(), noJitter)).toBe(2000);
        expect(getRetryDelay(0, rateLimited({ 'retry-after': 'soon' }), noJitter)).toBe(2000);
        expect(getRetryDelay(0, rateLimited({ 'retry-after': '120' }), noJitter)).toBe(10_000);
    });

    it('adds up to half a second of jitter', () => {
        expect(getRetryDelay(0, rateLimited({ 'retry-after': '1' }), () => 0.999)).toBe(1499);
    });

    it('uses exponential back-off for other errors', () => {
        expect(getRetryDelay(0, httpError(503))).toBe(1000);
        expect(getRetryDelay(1, httpError(503))).toBe(2000);
    });

    it('parses an HTTP date', () => {
        const now = Date.parse('2026-12-13T00:00:00Z');
        expect(parseRetryAfterMs('Sun, 13 Dec 2026 00:00:05 GMT', now)).toBe(5000);
    });
});

describe('getErrorMessage', () => {
    const fallback = 'Fallback';

    it('reads the nested message from a standard error envelope', () => {
        const error = { response: { status: 403, data: { success: false, error: { code: 'FORBIDDEN', message: 'Voting is disabled' } } } };
        expect(getErrorMessage(error, fallback)).toBe('Voting is disabled');
    });

    it('reads a string error body', () => {
        expect(getErrorMessage({ response: { data: { error: 'Nope' } } }, fallback)).toBe('Nope');
    });

    it('reads a message body', () => {
        expect(getErrorMessage({ response: { data: { message: 'Slow down' } } }, fallback)).toBe('Slow down');
    });

    it('uses the fallback instead of a transport message or a non-string body', () => {
        expect(getErrorMessage({ message: 'Request failed with status code 500', response: { data: { error: { code: 'X' } } } }, fallback)).toBe(fallback);
    });

    it('handles strings, Error objects and empty values', () => {
        expect(getErrorMessage('Plain', fallback)).toBe('Plain');
        expect(getErrorMessage(new Error('Network Error'), fallback)).toBe('Network Error');
        expect(getErrorMessage(null, fallback)).toBe(fallback);
        expect(getErrorMessage({ message: { nested: true } }, fallback)).toBe(fallback);
    });
});
