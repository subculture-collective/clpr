import { act, renderHook, waitFor } from '@testing-library/react';
import { beforeEach, expect, it, vi } from 'vitest';
import { useSearchHistory } from './useSearchHistory';

const auth = vi.hoisted(() => ({ isAuthenticated: true }));
const api = vi.hoisted(() => ({ getSearchHistory: vi.fn(), clearSearchHistory: vi.fn() }));
vi.mock('../context/AuthContext', () => ({ useAuth: () => auth }));
vi.mock('../lib/search-api', () => ({ searchApi: api }));

beforeEach(() => {
  auth.isAuthenticated = true;
  api.getSearchHistory.mockReset().mockResolvedValue([{ query: 'clutch', result_count: 1, created_at: '2026-12-23T00:00:00Z' }]);
  api.clearSearchHistory.mockReset().mockResolvedValue(undefined);
});

it('clears the account history, not only this browser', async () => {
  const { result } = renderHook(() => useSearchHistory());
  await waitFor(() => expect(result.current.history).toHaveLength(1));
  await act(() => result.current.clearHistory());
  expect(api.clearSearchHistory).toHaveBeenCalledOnce();
  expect(result.current.history).toHaveLength(0);
});

it('keeps the list when the server could not clear it', async () => {
  vi.spyOn(console, 'error').mockImplementation(() => {});
  api.clearSearchHistory.mockRejectedValue(new Error('offline'));
  const { result } = renderHook(() => useSearchHistory());
  await waitFor(() => expect(result.current.history).toHaveLength(1));
  await act(() => result.current.clearHistory());
  expect(result.current.history).toHaveLength(1);
  expect(result.current.error).toBeTruthy();
});
