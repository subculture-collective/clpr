import { expect, test, type Page } from '@playwright/test';
import axe from 'axe-core';

const clip = {
    id: '11111111-2222-3333-4444-555555555555',
    twitch_clip_id: 'demo-clip',
    twitch_clip_url: 'https://clips.twitch.tv/mock-demo',
    embed_url: 'https://clips.twitch.tv/embed?clip=mock-demo&parent=localhost',
    title: 'Accessible Demo Clip',
    creator_name: 'Demo Creator',
    broadcaster_name: 'Demo Broadcaster',
    game_name: 'Demo Game',
    thumbnail_url: 'https://placehold.co/640x360',
    duration: 30,
    view_count: 100,
    vote_score: 5,
    comment_count: 0,
    favorite_count: 0,
    created_at: '2026-01-01T00:00:00Z',
    imported_at: '2026-01-01T00:00:00Z',
    is_featured: false,
    is_nsfw: false,
    is_removed: false,
};

const pageReadinessTimeout = 15_000;

async function mockPublicApi(page: Page) {
    await page.route('**/api/v1/**', async (route) => {
        const url = new URL(route.request().url());
        let status = 200;
        let body: unknown = {};
        if (
            url.pathname.endsWith('/auth/me') ||
            url.pathname.endsWith('/auth/refresh')
        ) {
            status = 401;
            body = { error: 'unauthorized' };
        } else if (/\/clips\/[^/]+\/topics$/.test(url.pathname)) {
            body = { topics: [] };
        } else if (/\/api\/v1\/clips\/[^/]+$/.test(url.pathname)) {
            body = { success: true, data: clip };
        } else if (url.pathname.includes('/comments')) {
            body = { comments: [], total: 0, has_more: false };
        } else if (url.pathname.endsWith('/search')) {
            body = {
                query: 'accessible',
                results: { clips: [clip], creators: [], games: [], tags: [] },
                counts: { clips: 1, creators: 0, games: 0, tags: 0 },
                meta: { page: 1, limit: 20, total_items: 1, total_pages: 1 },
            };
        } else if (url.pathname.includes('/feeds/clips')) {
            body = {
                success: true,
                clips: [clip],
                pagination: { total: 1, offset: 0, limit: 10, total_pages: 1, has_more: false },
            };
        } else if (url.pathname.includes('/suggestions')) {
            body = { suggestions: [] };
        } else if (
            /categories|tags|broadcasters|playlists|discovery-lists|games/.test(
                url.pathname,
            )
        ) {
            body = {
                data: [],
                categories: [],
                tags: [],
                broadcasters: [],
                playlists: [],
                games: [],
            };
        }
        await route.fulfill({
            status,
            contentType: 'application/json',
            body: JSON.stringify(body),
        });
    });
}

async function expectNoSeriousAxeViolations(page: Page) {
    await page.addScriptTag({ content: axe.source });
    const violations = await page.evaluate(async () => {
        const result = await window.axe.run(document, {
            runOnly: {
                type: 'tag',
                values: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'],
            },
        });
        return result.violations
            .filter(
                (violation) =>
                    violation.impact === 'critical' ||
                    violation.impact === 'serious',
            )
            .map(({ id, impact, help, nodes }) => ({
                id,
                impact,
                help,
                nodes: nodes.map(({ target, failureSummary }) => ({
                    target,
                    failureSummary,
                })),
            }));
    });
    expect(violations).toEqual([]);
}

test.beforeEach(async ({ page }) => {
    await mockPublicApi(page);
});

const criticalJourneys = [
    { name: 'home', path: '/', heading: /trending/i },
    { name: 'login', path: '/login', heading: /welcome to clpr/i },
    { name: 'search', path: '/search?q=accessible', heading: /search/i },
    { name: 'clip detail', path: `/clip/${clip.id}`, heading: clip.title },
    {
        name: 'community support',
        path: '/support',
        heading: /clpr is free/i,
    },
];

for (const viewport of [
    { name: 'desktop', width: 1280, height: 800 },
    { name: 'mobile', width: 375, height: 812 },
]) {
    for (const journey of criticalJourneys) {
        test(`${journey.name} has no serious or critical axe violations on ${viewport.name}`, async ({
            page,
        }) => {
            await page.setViewportSize(viewport);
            await page.goto(journey.path);
            await expect(
                page.getByRole('heading', { name: journey.heading }).first(),
            ).toBeVisible({
                timeout: pageReadinessTimeout,
            });
            await expectNoSeriousAxeViolations(page);
        });
    }
}

for (const path of ['/submit', '/settings', '/admin/moderation']) {
    test(`${path} preserves the accessible authentication boundary`, async ({
        page,
    }) => {
        await page.goto(path);
        await expect(page).toHaveURL(/\/login$/, {
            timeout: pageReadinessTimeout,
        });
        await expect(
            page.getByRole('button', { name: /continue with twitch/i }),
        ).toBeVisible({
            timeout: pageReadinessTimeout,
        });
        await expectNoSeriousAxeViolations(page);
    });
}

test('skip link transfers keyboard focus to main content', async ({ page }) => {
    await page.goto('/login');
    await expect(
        page.getByRole('button', { name: /continue with twitch/i }),
    ).toBeVisible();
    const skipLink = page.getByRole('link', { name: 'Skip to main content' });
    await skipLink.focus();
    await expect(skipLink).toBeFocused();
    await page.keyboard.press('Enter');
    await expect(page.locator('#main-content')).toBeFocused();
});

test('mobile navigation has touch-sized targets and restores focus on escape', async ({
    page,
}) => {
    await page.setViewportSize({ width: 375, height: 812 });
    await page.goto('/');
    const menuButton = page.getByRole('button', { name: 'Open menu' });
    await menuButton.click();
    const links = page
        .getByRole('navigation', { name: 'Mobile navigation' })
        .getByRole('link');
    for (let index = 0; index < (await links.count()); index += 1) {
        const box = await links.nth(index).boundingBox();
        expect(box?.height).toBeGreaterThanOrEqual(44);
    }
    await page.keyboard.press('Escape');
    await expect(menuButton).toBeFocused();
    await expect(menuButton).toHaveAttribute('aria-expanded', 'false');
});

test('pending search fits a phone without reporting zero matches', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 568 });
    let release!: () => void;
    const pending = new Promise<void>(resolve => { release = resolve; });
    await page.route('**/api/v1/search?*', async route => {
        await pending;
        await route.fallback();
    });
    try {
        await page.goto('/search?q=accessible', { waitUntil: 'domcontentloaded' });
        await expect(page.locator('main [aria-busy=true]').first()).toBeVisible();
        await expect(page.getByTestId('results-count')).toHaveCount(0);
        expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(320);
    } finally {
        release();
    }
    await expect(page.getByTestId('results-count')).toContainText('Found 1');
});

test('clip details use the full phone width when it fits the player', async ({ page }) => {
    await page.route('https://**.twitch.tv/**', route => route.abort());
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(`/clip/${clip.id}`);
    await expect(page.getByRole('link', { name: /watch on twitch/i })).toBeVisible();
    await expect(page.locator('iframe[src*="twitch.tv/embed"]')).toHaveCount(0);
    await page.setViewportSize({ width: 400, height: 844 });
    const frame = page.locator('iframe[src*="twitch.tv/embed"]');
    const play = page.getByRole('button', { name: /play .* with twitch/i });
    await expect(play).toBeVisible();
    await expect(frame).toHaveCount(0);
    await play.click();
    await expect(frame).toBeVisible();
    const box = await frame.boundingBox();
    expect(box?.width).toBe(400);
    expect(box?.height).toBeGreaterThanOrEqual(300);
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBe(400);
});

test('critical content reflows at narrow width and honors reduced motion', async ({
    page,
}) => {
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await page.setViewportSize({ width: 320, height: 568 });
    await page.goto('/search?q=accessible');
    await expect(
        page.getByRole('heading', { name: 'Search Results' }),
    ).toBeVisible();
    expect(
        await page.evaluate(
            () => matchMedia('(prefers-reduced-motion: reduce)').matches,
        ),
    ).toBe(true);
    expect(
        await page.evaluate(() => document.documentElement.scrollWidth),
    ).toBeLessThanOrEqual(320);
});

for (const width of [320, 360, 390, 434]) {
    test(`search tabs and sort do not overlap at ${width}px`, async ({
        page,
    }) => {
        await page.setViewportSize({ width, height: 800 });
        await page.goto('/search?q=accessible');
        const tabs = page.getByTestId('tab-twitch_categories');
        const sort = page.getByTestId('search-sort-select');
        const [tabBox, sortBox] = await Promise.all([
            tabs.boundingBox(),
            sort.boundingBox(),
        ]);
        expect(tabBox).not.toBeNull();
        expect(sortBox).not.toBeNull();
        expect(sortBox?.y ?? 0).toBeGreaterThanOrEqual(
            (tabBox?.y ?? 0) + (tabBox?.height ?? 0),
        );
    });
}

test('feed is poster-first with no Twitch iframe before interaction', async ({
    page,
}) => {
    await page.goto('/');
    await expect(page.locator('iframe[src*="twitch.tv/embed"]')).toHaveCount(0);
});

declare global {
    interface Window {
        axe: typeof axe;
    }
}


test('cookie preferences remain nonmodal and do not cover keyboard focus', async ({ page }) => {
    await mockPublicApi(page);
    await page.addInitScript(() => {
        localStorage.removeItem('clpr_consent_preferences');
        window.__CLPR_ANALYTICS_CONFIG__ = { enabled: false, autoConsent: false };
    });
    for (const width of [390, 1440]) {
        await page.setViewportSize({ width, height: 900 });
        await page.goto('/?sort=new');
        const banner = page.getByRole('region', { name: 'Privacy & Cookie Preferences' });
        await expect(banner).toBeVisible();
        await expect(page.getByRole('heading', { name: 'Accessible Demo Clip', exact: true })).toBeVisible({ timeout: pageReadinessTimeout });
        await expect(banner).not.toHaveAttribute('aria-modal');
        let reachedClip = false;
        for (let step = 0; step < 40; step++) {
            await page.keyboard.press('Tab');
            await expect.poll(() => page.evaluate(() => {
                const target = document.activeElement as HTMLElement;
                const overlay = document.querySelector('[aria-labelledby="consent-banner-title"]')!;
                if (!target.matches('a,button,input,select,textarea,summary') || overlay.contains(target)) return false;
                const rect = target.getBoundingClientRect();
                const bannerRect = overlay.getBoundingClientRect();
                return rect.width > 0 && rect.height > 0 && rect.bottom > bannerRect.top && rect.top < bannerRect.bottom;
            })).toBe(false);
            reachedClip ||= await page.evaluate(() => document.activeElement?.textContent?.includes('Accessible Demo Clip') ?? false);
        }
        expect(reachedClip).toBe(true);
        await page.getByRole('button', { name: 'Customize', exact: true }).click();
        for (const name of ['Functional cookies', 'Analytics cookies']) {
            await expect(page.getByRole('switch', { name, exact: true })).toBeVisible();
        }
        await expect(page.getByRole('switch', { name: /advertising/i })).toHaveCount(0);
        await page.keyboard.press('Escape');
        await expect(page.getByRole('button', { name: 'Customize', exact: true })).toBeFocused();
    }
});
