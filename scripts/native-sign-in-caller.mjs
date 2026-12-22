#!/usr/bin/env node
// Walks one native sign-in by hand, as an app would, to check a deployed API
// with a real Twitch account. It ends the session it makes and prints no codes
// or tokens. See docs/product/native-sign-in.md.
//
//   node scripts/native-sign-in-caller.mjs https://staging.example ios
import { createHash, randomBytes } from 'node:crypto';
import { createInterface } from 'node:readline/promises';

const [base, client = 'android'] = process.argv.slice(2);
if (!base || !/^https?:$/.test(new URL(base).protocol) || !['ios', 'android'].includes(client)) {
  console.error('usage: native-sign-in-caller.mjs <site address> [ios|android]');
  process.exit(2);
}

const random = () => randomBytes(32).toString('base64url');
const api = (path) => new URL(`/api/v1/auth/${path}`, base);

function check(name, passed, detail = '') {
  console.log(`${passed ? 'ok  ' : 'FAIL'} ${name}${passed || !detail ? '' : ` (${detail})`}`);
  if (!passed) throw new Error(name);
}

async function call(path, { body, token, method = body ? 'POST' : 'GET' } = {}) {
  const response = await fetch(api(path), {
    method,
    redirect: 'manual',
    headers: {
      ...(body && { 'Content-Type': 'application/json' }),
      ...(token && { Authorization: `Bearer ${token}` }),
    },
    body: body && JSON.stringify(body),
  });
  // Clearing a cookie, as signing out does, leaves its value empty.
  const cookies = response.headers.getSetCookie().map((cookie) => cookie.split(';')[0].split('='));
  const leaked = cookies
    .filter(([name, value]) => value && ['access_token', 'refresh_token', 'mfa_challenge'].includes(name))
    .map(([name]) => name);
  check(`${path.split('?')[0]} sets no session cookie`, leaked.length === 0, leaked.join(', '));
  return { status: response.status, body: await response.json().catch(() => ({})) };
}

async function main(prompt) {
  const state = random();
  const verifier = random();
  const start = api('twitch');
  start.search = new URLSearchParams({
    client,
    state,
    code_challenge: createHash('sha256').update(verifier).digest('base64url'),
    code_challenge_method: 'S256',
  });
  console.log(`Open this in a browser and sign in on Twitch within five minutes:\n\n${start}\n`);
  const returned = new URL((await prompt.question('Paste the address you end on: ')).trim());
  check('the return address is /app/signed-in', returned.pathname === '/app/signed-in');
  check('the state is ours', returned.searchParams.get('state') === state);
  const code = returned.searchParams.get('code');
  check('Twitch approved the sign-in', Boolean(code), returned.searchParams.get('error') ?? 'no code');

  const exchange = { code, state, code_verifier: verifier };
  let session = await call('twitch/callback', { body: exchange });
  check('the exchange succeeds', session.status === 200, `status ${session.status}`);
  const replay = await call('twitch/callback', { body: exchange });
  check('the same code is refused the second time', replay.status === 400, `status ${replay.status}`);

  if (session.body.mfa_required) {
    check('no token arrives before the MFA code', !session.body.access_token && !session.body.refresh_token);
    const mfa = (await prompt.question('Authentication code: ')).trim();
    session = await call('mfa/verify-login', { body: { code: mfa, mfa_challenge: session.body.mfa_challenge } });
    check('the MFA code is accepted', session.status === 200, `status ${session.status}`);
  }
  check('the session holds both tokens', Boolean(session.body.access_token && session.body.refresh_token));

  let refreshToken = session.body.refresh_token;
  try {
    const me = await call('me', { token: session.body.access_token });
    check('the access token works', me.status === 200, `status ${me.status}`);
    const refreshed = await call('refresh', { body: { refresh_token: refreshToken } });
    check('the session refreshes', refreshed.status === 200, `status ${refreshed.status}`);
    check('refreshing replaces the refresh token', refreshed.body.refresh_token !== refreshToken);
    refreshToken = refreshed.body.refresh_token;
  } finally {
    const out = await call('logout', { body: { refresh_token: refreshToken } });
    check('signing out succeeds', out.status === 200, `status ${out.status}`);
  }
  const after = await call('refresh', { body: { refresh_token: refreshToken } });
  check('the session is over', after.status === 401, `status ${after.status}`);
}

const prompt = createInterface({ input: process.stdin, output: process.stdout });
try {
  await main(prompt);
  console.log('\nThe native sign-in works.');
} catch (error) {
  console.error(`\nStopped: ${error.message}`);
  process.exitCode = 1;
} finally {
  prompt.close();
}
