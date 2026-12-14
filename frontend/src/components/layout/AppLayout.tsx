import { lazy, Suspense, useEffect, useRef } from 'react';
import { Outlet, useLocation, useNavigationType } from 'react-router-dom';
import { RouteErrorBoundary } from '../RouteErrorBoundary';
import { SkipLink } from '../ui/SkipLink';
import { CONSENT_BANNER_SLOT_ID } from '../consent/ConsentBanner';
import { Footer } from './Footer';
import { Header } from './Header';
import { CategoriesNav } from './CategoriesNav';
import { MobileBottomNav } from './MobileBottomNav';
import { OfflineIndicator } from '../OfflineIndicator';
import { useOfflineCacheInit } from '@/hooks/useOfflineCache';
import { useSyncManager } from '@/hooks/useSyncManager';
import { useAuth } from '@/context/AuthContext';

const QueueWidget = lazy(() =>
    import('../queue/QueueWidget').then((module) => ({ default: module.QueueWidget })),
);

export function AppLayout() {
    const location = useLocation();
    const navigationType = useNavigationType();
    const { isAuthenticated } = useAuth();
    const isAdminWorkspace = location.pathname.startsWith('/admin/') || location.pathname === '/moderation/users';
    const isDiscovery = location.pathname === '/' || /^\/(discover|creators|broadcaster|categories|twitch-category|topics|tags|search)(\/|$)/.test(location.pathname);
    const scrollPositionsRef = useRef(new Map<string, number>());

    // Initialize offline cache on app start
    useOfflineCacheInit();

    // Initialize sync manager
    useSyncManager();

    // New routes start at the top; browser back/forward restores the prior position.
    useEffect(() => {
        document.body.style.overflow = '';
        const scrollPositions = scrollPositionsRef.current;
        const targetPosition = navigationType === 'POP'
            ? scrollPositions.get(location.key) ?? 0
            : 0;
        try {
            if (typeof window.scrollTo === 'function') {
                window.scrollTo(0, targetPosition);
            }
        } catch {
            // no-op in environments where scrollTo is not implemented
        }

        return () => {
            scrollPositions.set(location.key, window.scrollY);
        };
    }, [location.key, navigationType]);

    return (
        <div className='min-h-screen flex flex-col bg-background text-foreground'>
            <SkipLink targetId='main-content' label='Skip to main content' />
            {/* The consent banner moves here when its overlay would cover a Twitch player */}
            <div id={CONSENT_BANNER_SLOT_ID} />
            <Header />
            {isDiscovery && <CategoriesNav />}
            <main id='main-content' className='min-w-0 flex-1 pb-20 md:pb-0' tabIndex={-1}>
                <RouteErrorBoundary>
                    <Outlet />
                </RouteErrorBoundary>
            </main>
            {!isAdminWorkspace && <div className='pb-20 md:pb-0'><Footer /></div>}
            {!isAdminWorkspace && <MobileBottomNav />}
            <OfflineIndicator />
            {isAuthenticated && !isAdminWorkspace && (
                <Suspense fallback={null}>
                    <QueueWidget />
                </Suspense>
            )}
        </div>
    );
}
