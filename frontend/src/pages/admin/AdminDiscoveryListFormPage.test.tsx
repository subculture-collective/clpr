import { Route, Routes } from 'react-router-dom';
import { describe, expect, it, vi } from 'vitest';
import { discoveryListApi } from '../../lib/discovery-list-api';
import { render, screen } from '../../test/test-utils';
import { AdminDiscoveryListFormPage } from './AdminDiscoveryListFormPage';

vi.mock('../../lib/discovery-list-api', () => ({
  discoveryListApi: { getDiscoveryList: vi.fn(), getDiscoveryListClips: vi.fn(), admin: {} },
}));

describe('AdminDiscoveryListFormPage', () => {
  it('loads a long list in the pages the API allows', async () => {
    const api = vi.mocked(discoveryListApi);
    const clips = Array.from({ length: 120 }, (_, i) => ({
      id: `clip-${i}`,
      title: `Clip ${i}`,
      thumbnail_url: 'https://example.com/clip.jpg',
      view_count: i,
    }));
    api.getDiscoveryList.mockResolvedValue({ id: 'list', name: 'Best of', description: '', is_featured: false } as never);
    api.getDiscoveryListClips.mockImplementation(async (_id, params) => {
      const { limit = 20, offset = 0 } = params ?? {};
      return { clips: clips.slice(offset, offset + limit), has_more: offset + limit < clips.length } as never;
    });

    window.history.pushState({}, '', '/admin/discovery-lists/list/edit');
    render(
      <Routes>
        <Route path="/admin/discovery-lists/:id/edit" element={<AdminDiscoveryListFormPage />} />
      </Routes>,
    );

    expect(await screen.findByText('Clips (120)')).toBeInTheDocument();
    expect(api.getDiscoveryListClips.mock.calls.map(([, params]) => params)).toEqual([
      { limit: 100, offset: 0 },
      { limit: 100, offset: 100 },
    ]);
  });
});
