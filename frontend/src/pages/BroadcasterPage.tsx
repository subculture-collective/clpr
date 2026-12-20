import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { CountdownFeatures } from '../components/countdown/CountdownFeatures';
import { useState } from 'react';
import { Navigate, useParams } from 'react-router-dom';
import { Container, SEO } from '../components';
import { ClipGridCard } from '../components/clip';
import { Avatar, Button, ResourceUnavailable } from '../components/ui';
import { Spinner } from '../components';
import { LiveBadge } from '../components/broadcaster';
import {
    fetchBroadcasterProfile,
    fetchBroadcasterClips,
    followBroadcaster,
    unfollowBroadcaster,
    fetchBroadcasterLiveStatus,
} from '../lib/broadcaster-api';
import { apiClient } from '../lib/api';
import { useAuth } from '../context/AuthContext';
import { useToast } from '../context/ToastContext';
import { isNotFoundError } from '../lib/error-utils';

export function BroadcasterPage() {
    const { broadcasterId } = useParams<{ broadcasterId: string }>();
    const { isAuthenticated } = useAuth();
    const { showToast } = useToast();
    const queryClient = useQueryClient();
    const [page, setPage] = useState(1);
    const [sortBy, setSortBy] = useState<'recent' | 'popular' | 'trending'>(
        'recent',
    );

    // Fetch broadcaster profile
    const {
        data: profile,
        isLoading: isLoadingProfile,
        error: profileError,
        refetch: refetchProfile,
    } = useQuery({
        queryKey: ['broadcaster', broadcasterId],
        queryFn: () => fetchBroadcasterProfile(broadcasterId!),
        enabled: !!broadcasterId,
    });

    // Fetch live status
    const { data: liveStatus } = useQuery({
        queryKey: ['broadcasterLiveStatus', broadcasterId],
        queryFn: () => fetchBroadcasterLiveStatus(broadcasterId!),
        enabled: !!broadcasterId,
        refetchInterval: 30000, // Refetch every 30 seconds
    });

    // Fetch broadcaster clips
    const { data: clipsData, isLoading: isLoadingClips } = useQuery({
        queryKey: ['broadcasterClips', broadcasterId, page, sortBy],
        queryFn: () =>
            fetchBroadcasterClips(broadcasterId!, {
                page,
                limit: 20,
                sort: sortBy,
            }),
        enabled: !!broadcasterId,
    });

    // Fetch broadcaster ranking data
    const { data: rankingData } = useQuery({
        queryKey: ['broadcaster-ranking', broadcasterId],
        queryFn: async () => {
            const res = await apiClient.get<{
                success: boolean;
                data: Array<{
                    broadcaster_id: string;
                    engagement_score: number;
                }>;
            }>('/broadcasters/rankings?limit=100');
            const rankings = res.data?.data || [];
            const idx = rankings.findIndex(
                r => r.broadcaster_id === broadcasterId,
            );
            if (idx >= 0) {
                return {
                    rank: idx + 1,
                    engagement_score: rankings[idx].engagement_score,
                };
            }
            return null;
        },
        enabled: !!broadcasterId,
    });

    // Follow mutation
    const followMutation = useMutation({
        mutationFn: () => followBroadcaster(broadcasterId!),
        onSuccess: () => {
            queryClient.invalidateQueries({
                queryKey: ['broadcaster', broadcasterId],
            });
            showToast('Successfully followed creator', 'success');
        },
        onError: () => {
            showToast('Failed to follow creator', 'error');
        },
    });

    // Unfollow mutation
    const unfollowMutation = useMutation({
        mutationFn: () => unfollowBroadcaster(broadcasterId!),
        onSuccess: () => {
            queryClient.invalidateQueries({
                queryKey: ['broadcaster', broadcasterId],
            });
            showToast('Successfully unfollowed creator', 'success');
        },
        onError: () => {
            showToast('Failed to unfollow creator', 'error');
        },
    });

    const handleFollowToggle = () => {
        if (!isAuthenticated) {
            showToast('Please log in to follow creators', 'error');
            return;
        }

        if (profile?.is_following) {
            unfollowMutation.mutate();
        } else {
            followMutation.mutate();
        }
    };

    if (isLoadingProfile) {
        return (
            <Container className='py-8'>
                <div className='flex justify-center items-center min-h-100'>
                    <Spinner size='xl' />
                </div>
            </Container>
        );
    }

    if (profileError || !profile) {
        const notFound = !profileError || isNotFoundError(profileError);
        // Search lists people who make clips as well as streamers. Someone
        // with no channel here has a page of the clips they made.
        if (notFound && /^\d+$/.test(broadcasterId ?? '')) {
            return <Navigate to={`/creator/${broadcasterId}`} replace />;
        }
        return (
            <>
                <SEO title={notFound ? 'Creator not found' : 'Creator unavailable'} noindex />
                <Container className='py-8'>
                    {notFound ?
                        <ResourceUnavailable
                            kind='not-found'
                            title="This creator isn't here"
                            description="We don't have a creator page for this link yet."
                            links={[
                                { label: 'Browse creators', href: '/creators' },
                                { label: 'Back to the feed', href: '/' },
                            ]}
                        />
                    :   <ResourceUnavailable
                            kind='error'
                            title="We couldn't load this creator"
                            description='Check your connection and try again.'
                            onRetry={() => void refetchProfile()}
                            links={[{ label: 'Back to the feed', href: '/' }]}
                        />
                    }
                </Container>
            </>
        );
    }

    return (
        <>
            <SEO
                title={`${profile.display_name} - Creator Profile`}
                description={`View all clips featuring ${profile.display_name} on clpr`}
            />
            <Container className='py-8'>
                {/* Broadcaster Profile Header */}
                <div className='mb-8'>
                    <div className='flex flex-col md:flex-row items-start md:items-center gap-6 mb-6'>
                        {/* Avatar */}
                        <Avatar
                            src={profile.avatar_url}
                            alt=''
                            fallback={profile.display_name}
                            frameClassName='h-24 w-24 border-4 border-primary text-4xl md:h-32 md:w-32'
                            className='shrink-0'
                        />

                        {/* Info */}
                        <div className='min-w-0 flex-1'>
                            <div className='flex flex-wrap items-center gap-3 mb-2'>
                                <h1 className='min-w-0 break-words text-4xl font-bold'>
                                    {profile.display_name}
                                </h1>
                                <LiveBadge
                                    liveStatus={liveStatus}
                                    showViewers={true}
                                    showDuration={true}
                                    size='lg'
                                    clickable={true}
                                    onClick={() =>
                                        window.open(
                                            profile.twitch_url,
                                            '_blank',
                                            'noopener,noreferrer',
                                        )
                                    }
                                />
                            </div>
                            {profile.bio && (
                                <p className='text-muted-foreground mb-4 break-words'>
                                    {profile.bio}
                                </p>
                            )}

                            <CountdownFeatures broadcasterId={profile.broadcaster_id} />

                            {/* Stats */}
                            <div className='flex flex-wrap gap-6 text-sm'>
                                <div>
                                    <span className='font-semibold'>
                                        {profile.total_clips}
                                    </span>
                                    <span className='text-muted-foreground ml-1'>
                                        Clips
                                    </span>
                                </div>
                                <div>
                                    <span className='font-semibold'>
                                        {profile.follower_count}
                                    </span>
                                    <span className='text-muted-foreground ml-1'>
                                        Followers
                                    </span>
                                </div>
                                <div>
                                    <span className='font-semibold'>
                                        {profile.total_views.toLocaleString()}
                                    </span>
                                    <span className='text-muted-foreground ml-1'>
                                        Total Views
                                    </span>
                                </div>
                                <div>
                                    <span className='font-semibold'>
                                        {profile.avg_vote_score.toFixed(1)}
                                    </span>
                                    <span className='text-muted-foreground ml-1'>
                                        Avg Score
                                    </span>
                                </div>
                                {rankingData && (
                                    <>
                                        <div>
                                            <span className='font-semibold'>
                                                {rankingData.engagement_score.toLocaleString()}
                                            </span>
                                            <span className='text-muted-foreground ml-1'>
                                                Engagement Score
                                            </span>
                                        </div>
                                        <div>
                                            <span className='font-semibold'>
                                                #{rankingData.rank}
                                            </span>
                                            <span className='text-muted-foreground ml-1'>
                                                Rank
                                            </span>
                                        </div>
                                    </>
                                )}
                            </div>
                        </div>

                        {/* Actions */}
                        <div className='flex flex-col gap-2'>
                            <Button
                                onClick={handleFollowToggle}
                                disabled={
                                    followMutation.isPending ||
                                    unfollowMutation.isPending
                                }
                                variant={
                                    profile.is_following ? 'outline' : 'primary'
                                }
                            >
                                {(
                                    followMutation.isPending ||
                                    unfollowMutation.isPending
                                ) ?
                                    <Spinner size='sm' />
                                : profile.is_following ?
                                    'Unfollow'
                                :   'Follow'}
                            </Button>
                            <Button
                                variant='outline'
                                onClick={() =>
                                    window.open(
                                        profile.twitch_url,
                                        '_blank',
                                        'noopener,noreferrer',
                                    )
                                }
                            >
                                View on Twitch
                            </Button>
                        </div>
                    </div>
                </div>

                {/* Sort Controls */}
                <div className='mb-6 flex flex-wrap items-center gap-x-4 gap-y-2'>
                    <h2 className='text-2xl font-bold'>Clips</h2>
                    <div className='flex flex-wrap gap-2'>
                        <Button
                            size='sm'
                            variant={
                                sortBy === 'recent' ? 'primary' : 'outline'
                            }
                            onClick={() => {
                                setSortBy('recent');
                                setPage(1);
                            }}
                            aria-label='Sort clips by most recent'
                        >
                            Recent
                        </Button>
                        <Button
                            size='sm'
                            variant={
                                sortBy === 'popular' ? 'primary' : 'outline'
                            }
                            onClick={() => {
                                setSortBy('popular');
                                setPage(1);
                            }}
                            aria-label='Sort clips by most popular'
                        >
                            Popular
                        </Button>
                        <Button
                            size='sm'
                            variant={
                                sortBy === 'trending' ? 'primary' : 'outline'
                            }
                            onClick={() => {
                                setSortBy('trending');
                                setPage(1);
                            }}
                            aria-label='Sort clips by trending'
                        >
                            Trending
                        </Button>
                    </div>
                </div>

                {/* Clips Grid */}
                {isLoadingClips ?
                    <div className='flex justify-center items-center min-h-50'>
                        <Spinner size='lg' />
                    </div>
                : clipsData && (clipsData.data ?? []).length > 0 ?
                    <>
                        <div className='grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-6 mb-8'>
                            {(clipsData.data ?? []).map(clip => (
                                <ClipGridCard key={clip.id} clip={clip} />
                            ))}
                        </div>

                        {/* Pagination */}
                        {clipsData.meta.total_pages > 1 && (
                            <div className='flex justify-center gap-2'>
                                <Button
                                    variant='outline'
                                    onClick={() =>
                                        setPage(p => Math.max(1, p - 1))
                                    }
                                    disabled={page === 1}
                                >
                                    Previous
                                </Button>
                                <span className='flex items-center px-4'>
                                    Page {page} of {clipsData.meta.total_pages}
                                </span>
                                <Button
                                    variant='outline'
                                    onClick={() => setPage(p => p + 1)}
                                    disabled={
                                        page >= clipsData.meta.total_pages
                                    }
                                >
                                    Next
                                </Button>
                            </div>
                        )}
                    </>
                :   <div className='text-center text-muted-foreground py-12'>
                        <p>No clips found for this creator.</p>
                    </div>
                }
            </Container>
        </>
    );
}
