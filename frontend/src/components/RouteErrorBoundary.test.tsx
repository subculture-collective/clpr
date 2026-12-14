import { describe, it, expect } from 'vitest';
import { render, screen } from '@testing-library/react';
import { MemoryRouter, Link, Route, Routes } from 'react-router-dom';
import { I18nextProvider } from 'react-i18next';
import userEvent from '@testing-library/user-event';
import i18n from '@/i18n/config';
import { RouteErrorBoundary } from './RouteErrorBoundary';
import { allowTestConsole } from '../test/setup';

function Broken(): never {
  throw new Error('page exploded');
}

function Shell() {
  return (
    <I18nextProvider i18n={i18n}>
      <nav>
        <Link to='/ok'>go ok</Link>
        <Link to='/broken'>go broken</Link>
      </nav>
      <RouteErrorBoundary>
        <Routes>
          <Route path='/broken' element={<Broken />} />
          <Route path='/ok' element={<div>ok page</div>} />
        </Routes>
      </RouteErrorBoundary>
    </I18nextProvider>
  );
}

describe('RouteErrorBoundary', () => {
  it('keeps the navigation and recovers on navigation', async () => {
    allowTestConsole('error', /^%o/);
    allowTestConsole('error', /Error caught by boundary:.*page exploded/);
    const user = userEvent.setup();
    render(
      <MemoryRouter initialEntries={['/broken']}>
        <Shell />
      </MemoryRouter>,
    );

    expect(screen.getByRole('alert')).toBeInTheDocument();
    expect(screen.getByText('go ok')).toBeInTheDocument();

    await user.click(screen.getByText('go ok'));
    expect(screen.getByText('ok page')).toBeInTheDocument();
    expect(screen.queryByRole('alert')).not.toBeInTheDocument();
  });
});
