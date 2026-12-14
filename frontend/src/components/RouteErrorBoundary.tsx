import type { ReactNode } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { useTranslation } from 'react-i18next';
import ErrorBoundary from './ErrorBoundary';
import { reloadOnceForChunkError } from '@/lib/chunk-reload';

function RouteErrorFallback() {
  const { t } = useTranslation();
  return (
    <div role='alert' className='mx-auto max-w-md px-4 py-16 text-center'>
      <h1 className='mb-3 text-2xl font-bold'>{t('error.somethingWentWrong')}</h1>
      <p className='mb-6 text-muted-foreground'>{t('error.unexpectedError')}</p>
      <div className='flex flex-col justify-center gap-3 sm:flex-row'>
        <button
          type='button'
          onClick={() => window.location.reload()}
          className='cursor-pointer rounded-lg bg-primary-400 px-6 py-2 text-background transition-colors hover:bg-primary-300'
        >
          {t('common.reloadPage')}
        </button>
        <Link
          to='/'
          className='rounded-lg bg-gray-200 px-6 py-2 text-gray-900 transition-colors hover:bg-gray-300 dark:bg-gray-700 dark:text-white dark:hover:bg-gray-600'
        >
          {t('common.goHome')}
        </Link>
      </div>
    </div>
  );
}

/**
 * Error boundary for the page area of a route. A render error or a missing
 * lazy chunk replaces only the page, so the header and navigation keep
 * working, and navigating to another location clears the error. A stale chunk
 * after a deploy triggers one automatic reload.
 */
export function RouteErrorBoundary({ children }: { children: ReactNode }) {
  const location = useLocation();
  return (
    <ErrorBoundary
      resetKeys={[location.key]}
      onError={(error) => {
        reloadOnceForChunkError(error);
      }}
      fallback={() => <RouteErrorFallback />}
    >
      {children}
    </ErrorBoundary>
  );
}
