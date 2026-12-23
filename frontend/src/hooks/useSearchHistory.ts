import { useState, useEffect, useCallback } from 'react';
import { searchApi } from '../lib/search-api';
import { useAuth } from '../context/AuthContext';
import type { SearchHistoryItem } from '../types/search';

/**
 * Hook for managing search history with backend sync
 * Falls back to localStorage if user is not authenticated
 */
export function useSearchHistory() {
    const [history, setHistory] = useState<SearchHistoryItem[]>([]);
    const [loading, setLoading] = useState(false);
    const [error, setError] = useState<string | null>(null);
    const { isAuthenticated } = useAuth();

    // Load history from backend or localStorage
    const loadHistory = useCallback(async () => {
        setLoading(true);
        setError(null);

        try {
            if (isAuthenticated) {
                // Load from backend
                const items = await searchApi.getSearchHistory(20);
                setHistory(items);
            } else {
                // Load from localStorage
                const localHistory = localStorage.getItem('searchHistory');
                if (localHistory) {
                    try {
                        const parsed = JSON.parse(localHistory);
                        setHistory(parsed);
                    } catch {
                        // Corrupted data, reset to empty
                        setHistory([]);
                        localStorage.removeItem('searchHistory');
                    }
                } else {
                    setHistory([]);
                }
            }
        } catch (err) {
            // Fallback to localStorage if backend fails
            const localHistory = localStorage.getItem('searchHistory');
            if (localHistory) {
                try {
                    const parsed = JSON.parse(localHistory);
                    setHistory(parsed);
                } catch {
                    // Corrupted data, reset to empty
                    setHistory([]);
                    localStorage.removeItem('searchHistory');
                }
            }

            // Only set error if it's not an auth error (401/403)
            const isAuthError =
                err instanceof Error &&
                (err.message.includes('401') ||
                    err.message.includes('403') ||
                    err.message.includes('Unauthorized') ||
                    err.message.includes('Forbidden'));

            if (!isAuthError) {
                setError('Failed to load search history');
                console.error('Error loading search history:', err);
            }
        } finally {
            setLoading(false);
        }
    }, [isAuthenticated]);

    // Add search to history
    const addToHistory = useCallback(
        (query: string, resultCount: number = 0) => {
            const item: SearchHistoryItem = {
                query,
                result_count: resultCount,
                created_at: new Date().toISOString(),
            };

            // Update local state
            setHistory(prev => {
                const filtered = (prev || []).filter(h => h.query !== query);
                return [item, ...filtered].slice(0, 20);
            });

            // Update localStorage as backup
            const localHistory = localStorage.getItem('searchHistory');
            let items: SearchHistoryItem[] = [];
            if (localHistory) {
                try {
                    items = JSON.parse(localHistory);
                } catch {
                    items = [];
                }
            }
            items = [item, ...items.filter(h => h.query !== query)].slice(
                0,
                20,
            );
            localStorage.setItem('searchHistory', JSON.stringify(items));

            // Backend sync happens automatically via search API tracking
        },
        [],
    );

    // Clear history
    const clearHistory = useCallback(async () => {
        setLoading(true);
        setError(null);

        try {
            if (isAuthenticated) await searchApi.clearSearchHistory();
            localStorage.removeItem('searchHistory');
            setHistory([]);
        } catch (err) {
            setError('Failed to clear search history');
            console.error('Error clearing search history:', err);
        } finally {
            setLoading(false);
        }
    }, [isAuthenticated]);

    // Load on mount and when auth state changes
    useEffect(() => {
        loadHistory();
    }, [loadHistory]);

    return {
        history,
        loading,
        error,
        addToHistory,
        clearHistory,
        refresh: loadHistory,
    };
}
