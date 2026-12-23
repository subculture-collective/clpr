import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, expect, it, vi } from 'vitest';
import { WatchHistoryPage } from './WatchHistoryPage';

const get = vi.hoisted(() => vi.fn());
const showToast = vi.hoisted(() => vi.fn());
vi.mock('@/hooks', () => ({ useAuth: () => ({ isAuthenticated: true }), useToast: () => ({ showToast }) }));
vi.mock('@/lib/api', () => ({ default: { get, delete: vi.fn() } }));

const entry = (id: string) => ({
  id, clip_id: id, watched_at: '2026-12-23T00:00:00Z', progress_seconds: 3, duration_seconds: 30,
  progress_percent: 10, completed: false, clip: { id, title: `Clip ${id}` },
});

afterEach(() => vi.unstubAllGlobals());

it('loads the next page without repeating a clip', async () => {
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue(
    new Response(JSON.stringify({ history: [entry('a'), entry('b')], has_more: true })),
  ));
  get.mockResolvedValue({ data: { history: [entry('b'), entry('c')], has_more: false } });
  render(<MemoryRouter><WatchHistoryPage /></MemoryRouter>);

  fireEvent.click(await screen.findByRole('button', { name: 'Load more' }));

  await waitFor(() => expect(screen.getByText('Clip c')).toBeInTheDocument());
  expect(get).toHaveBeenCalledWith('/watch-history', { params: { filter: 'all', offset: 2 } });
  expect(screen.getAllByText('Clip b')).toHaveLength(1);
  expect(screen.queryByRole('button', { name: 'Load more' })).not.toBeInTheDocument();
});
