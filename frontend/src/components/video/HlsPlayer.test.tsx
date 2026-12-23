import { fireEvent, render, screen } from '@/test/test-utils';
import { describe, expect, it, vi } from 'vitest';
import { HlsPlayer } from './HlsPlayer';

describe('HlsPlayer', () => {
  it('leaves a video file to the browser', () => {
    const play = vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue();
    const { container } = render(<HlsPlayer src='/clip.mp4' isFile quality='auto' autoQuality />);
    const video = container.querySelector('video')!;

    expect(video.getAttribute('src')).toBe('/clip.mp4');
    expect(screen.getByText('Loading video...')).toBeInTheDocument();
    fireEvent.loadedMetadata(video);
    expect(play).toHaveBeenCalledOnce();
    expect(screen.queryByText('Loading video...')).not.toBeInTheDocument();
    fireEvent.error(video);
    expect(screen.getByText('This video could not be played')).toBeInTheDocument();
  });
});
