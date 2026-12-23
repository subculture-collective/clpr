---
title: "Sign-in for the native apps"
summary: "One Twitch sign-in contract for the iOS and Android apps, built on the login the website already uses."
tags: ["product", "ios", "android", "auth"]
area: "product"
status: "stable"
owner: "team-core"
version: "1.0"
last_reviewed: 2026-12-21
---

# Sign-in for the native apps

This is how both apps sign in, decided in
[#1440](https://github.com/subculture-collective/clpr/issues/1440). The project
owner approved it on December 21, 2026. The server side is
[#1445](https://github.com/subculture-collective/clpr/issues/1445). Both apps
use it since December 23, 2026. The iPhone app can only return from the browser
once SUBCULT has a paid Apple membership; until then development builds show
Twitch's page inside the app.

## Decision

The apps use the login the website has, in the phone's own browser. The server
sends the result to the app instead of the website, and returns the session in
the response body instead of in cookies.

No separate handoff code is needed, which an earlier note on #1440 proposed. The
code Twitch returns only works with CLPR's client secret. When Twitch returns a
code, the server records which sign-in it came back to: website or app, the `state`
and the challenge. It later accepts the code only for that sign-in, with the
verifier that never left the app. Seeing the whole return address isn't enough.

## Steps

1. The app makes a random `state` and PKCE `code_verifier`, and opens
   `GET /api/v1/auth/twitch?client=android&state=…&code_challenge=…&code_challenge_method=S256`
   in an Auth Tab on Android or `ASWebAuthenticationSession` on iOS.
2. The person signs in on Twitch, which returns to the server's existing callback.
3. The server sees which client started this state and redirects to
   `https://clpr.tv/app/signed-in?code=…&state=…`. The phone hands that address
   to the app and closes the browser.
4. The app checks that `state` is its own, then sends `code`, `state` and
   `code_verifier` to `POST /api/v1/auth/twitch/callback`.
5. The response holds either a session or an MFA challenge:

   ```json
   {"mfa_required": false, "access_token": "…", "refresh_token": "…", "expires_in": 900}
   {"mfa_required": true, "mfa_challenge": "…", "expires_in": 300}
   ```

6. For MFA, the app shows its own code screen and sends the code with
   `mfa_challenge` to `POST /api/v1/auth/mfa/verify-login`, which returns the
   session. Backup codes work too.

After that the app sends `Authorization: Bearer`, refreshes with
`POST /api/v1/auth/refresh` and signs out with `POST /api/v1/auth/logout`. Both
accept the refresh token in the body. A refresh that answers 503 leaves the
session as it was, so the app keeps its token and tries again later.

## Server changes

| Change | Why |
| --- | --- |
| Accept `client=ios` or `client=android` and store it with the state. Refuse any other value, a missing S256 challenge or a state already in use | The callback address comes from a fixed list, never from the request |
| Redirect native sign-ins to `/app/signed-in`, also when the person cancels (`error=access_denied`) | Today a cancelled Twitch sign-in ends on a JSON error page |
| Tie each Twitch code to the sign-in it was returned to | Twitch isn't sent our PKCE challenge, so it can't check this for us |
| Return tokens, or the MFA challenge, in the body for native sign-ins, and set no cookies | The apps keep no cookies. Website sign-ins keep theirs and get no tokens in the body |
| Accept `mfa_challenge` in the body, only for challenges a native sign-in made | A website challenge must not turn into app tokens |
| Set no cookies when a refresh token arrives in the body | Same reason |
| Add `POST /api/v1/auth/logout-all`, and a "Sign out everywhere" button under Settings, Security | Someone who loses a phone needs a way to end its session from the website |
| Answer 503 instead of 401 when a refresh fails for any reason but the token | A short database outage would otherwise sign every app out |
| Serve `/app/signed-in` as a page that says to return to the app, without analytics | A phone that doesn't hand the address over would otherwise report the code |

CSRF checks stay as they are: they apply to requests with a session cookie, which
the apps never send.

## In the apps

- Tokens live in the Keychain, readable only on this device while it is unlocked,
  or encrypted with a key in Android Keystore. They are left out of backups, logs
  and crash reports.
- Only one refresh runs at a time. The old refresh token works for 10 more
  seconds, so a lost response can be retried; after that the person signs in again.
- A refresh that answers 401 signs the app out. A network error doesn't.
- Browsing never needs an account. Actions that do explain why, and continue
  after sign-in.
- Sessions last 7 days from the last use, like the website. An access token keeps
  working for up to 15 minutes after its session is revoked; a ban applies at once.
- The app doesn't offer "trust this device", because it stays signed in anyway.

## Why the callback is an https address

Any app can register a custom address such as `tv.clpr.app://`, and start its own
sign-in that looks like CLPR's. Only the app named in clpr.tv's association files
receives an https address. On Android that is `assetlinks.json`, which names our
release certificate, so debug builds need an entry on staging or a test login.
On iOS it needs iOS 17.4 and an Associated Domains entitlement, so real sign-in on
an iPhone waits for the Apple Developer Program.

Sources: [Android Auth Tab](https://developer.chrome.com/docs/android/custom-tabs/guide-auth-tab),
[Apple's callback reference](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/callback),
[RFC 8252](https://www.rfc-editor.org/rfc/rfc8252).

## Proof

`TestNativeSignInProtocol` in
`backend/cmd/api/native_sign_in_integration_test.go` checks this list against the
real routes, Postgres and Redis, with a stand-in for Twitch. The last item needs
a person: `node scripts/native-sign-in-caller.mjs <site address> ios` walks the
steps an app takes, ends the session it made and prints no codes or tokens.

- Unknown client, missing or plain challenge, reused state, wrong verifier,
  expired state, and the same code sent twice at once: no session.
- A code from one sign-in used in another: no session.
- Cancelled on Twitch: the app gets `access_denied`. An answer after five minutes:
  the app gets `sign_in_failed`.
- MFA on: no tokens before the code; five minutes and the failure limit end the
  challenge; a website challenge sent in the body is refused.
- Banned account: refused at sign-in, at refresh and on the next request.
- Refreshes sent at once all succeed.
- Refresh rotates; the old token fails after the grace period; logout and "sign
  out everywhere" revoke it.
- A website sign-in still sets cookies, returns no tokens and needs CSRF.
- One real Twitch sign-in on staging for each client, by someone with an account.

## For the project owner

**App Store rules affect iOS sign-in.** From
[Apple's guidelines](https://developer.apple.com/app-store/review/guidelines/), as
read on December 21, 2026:

- Rule 4.8 asks an app whose main account uses a social login to also offer a login
  that shares only a name and email and can hide the email, such as Sign in with
  Apple. There is an exception for clients of one specific service. CLPR has its
  own accounts, playlists and rankings, so I wouldn't count on it.
- Rule 5.1.1(v) asks an app that lets people create an account to let them delete
  it in the app. CLPR's automated deletion is
  [disabled](../LAUNCH_FEATURE_INVENTORY.md).

Neither affects the browse-only iOS app or an Android build installed outside
Play. Google Play has its own account deletion rule, to check before using Play.

Recommendation: release the browse-only app on iOS first, build sign-in on Android,
and settle these two before iOS sign-in goes to App Review.
