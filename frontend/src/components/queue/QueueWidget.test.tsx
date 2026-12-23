import { fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { expect, it, vi } from 'vitest';
import { QueueWidget } from './QueueWidget';

const reorder = vi.fn();
const items = ['First', 'Second', 'Third'].map((title, i) => ({
  id: `item-${i}`,
  clip_id: `clip-${i}`,
  clip: { id: `clip-${i}`, title, broadcaster_name: 'Streamer' },
}));

vi.mock('@/components/video', () => ({ VideoPlayer: () => null }));
vi.mock('@/context/AuthContext', () => ({ useAuth: () => ({ user: { id: 'user-1' } }) }));
vi.mock('@/hooks/useTwitchPlayerLayer', () => ({ useOverlapsTwitchPlayer: () => [false, vi.fn()] }));
vi.mock('@/hooks/useQueue', () => ({
  useQueue: () => ({ data: { items } }),
  useQueueCount: () => ({ data: items.length }),
  useRemoveFromQueue: () => ({ mutate: vi.fn() }),
  useReorderQueue: () => ({ mutate: reorder }),
}));

it('moves a dropped clip to the row it was dropped on, counting from 1', () => {
  render(<MemoryRouter><QueueWidget /></MemoryRouter>);
  fireEvent.click(screen.getByRole('button', { name: /queue/i }));
  const row = (title: string) => screen.getByText(title).closest('[draggable]')!;

  fireEvent.dragStart(row('Third'));
  fireEvent.drop(row('First'));

  expect(reorder).toHaveBeenCalledWith({ item_id: 'item-2', new_position: 1 });
});
