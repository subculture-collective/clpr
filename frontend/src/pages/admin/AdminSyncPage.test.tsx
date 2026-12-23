import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import apiClient from '@/lib/api';
import { render, screen } from '../../test/test-utils';
import { AdminSyncPage } from './AdminSyncPage';

vi.mock('@/lib/api', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/api')>()),
  default: { get: vi.fn(), post: vi.fn() },
}));

describe('AdminSyncPage', () => {
  const api = vi.mocked(apiClient);

  beforeEach(() => {
    vi.clearAllMocks();
    api.get.mockResolvedValue({ data: { status: 'ready', last_sync_at: '2026-12-01T12:00:00Z' } });
  });

  it('shows the last sync and what a sync did', async () => {
    api.post.mockResolvedValue({
      data: { clips_fetched: 12, clips_created: 7, clips_updated: 4, clips_skipped: 1, errors: ['one game failed'], duration_ms: 41500 },
    });
    render(<AdminSyncPage />);
    expect(await screen.findByText(new Date('2026-12-01T12:00:00Z').toLocaleString())).toBeInTheDocument();

    await userEvent.setup().click(screen.getByRole('button', { name: 'Sync now' }));

    expect(await screen.findByText('Sync finished')).toBeInTheDocument();
    expect(screen.getByText('7')).toBeInTheDocument();
    expect(screen.getByText('41.5 seconds')).toBeInTheDocument();
    expect(screen.getByText('one game failed')).toBeInTheDocument();
  });

  it.each([
    [{ response: { status: 524 } }, /may still be running/],
    [{ response: { status: 500 } }, /The sync failed/],
  ])('says whether the sync may still be running', async (error, message) => {
    api.post.mockRejectedValue(error);
    render(<AdminSyncPage />);
    await userEvent.setup().click(screen.getByRole('button', { name: 'Sync now' }));
    expect(await screen.findByRole('alert')).toHaveTextContent(message);
  });
});
