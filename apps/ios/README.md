# clpr for iOS

SwiftUI app for iOS 18 and later. It shows the ranked clip feed from the public
API, searches clips by text or by what was said in them, lets you browse by
countdown, playlist, creator, category and topic, and plays clips in Twitch's
own player. Each clip has its comments. None of that needs an account. With an
account, people can also vote, save clips, build playlists or have them made by
rules, keep a queue and see what they watched. They can write and vote on
comments, report clips, comments and the people who wrote them, and block people.
[Roadmap #1436](https://github.com/subculture-collective/clpr/issues/1436)
lists what comes next.

## Build and test

You need a Mac with Xcode 26.6 or later, an iOS simulator, XcodeGen 2.46.0 and Task.
From the repository root:

```bash
task mobile:ios:verify   # build and unit tests
task mobile:ios:ui       # UI tests, including the accessibility audit
```

Both use the first available iPhone simulator. To choose one, set
`CLPR_IOS_DESTINATION`, for example `platform=iOS Simulator,name=iPhone 17`.
To also check the feed against the live API, run
`TEST_RUNNER_CLPR_LIVE=1 task mobile:ios:ui`.

To work in Xcode, run `xcodegen generate` in this folder and open
`CLPR.xcodeproj`. The project file is generated, so change `project.yml` instead.

`CLPR_API_BASE_URL` in `project.yml` sets the API address; the default is
production. Tests read the shared responses in
[`docs/openapi/mobile`](../../docs/openapi/mobile/index.md).

Don't try features that need an account against production. `scripts/mobile-backend.sh up`
starts a disposable API with made-up accounts and real public clips, and prints how to
reach it. In a debug build that uses it, the sign-in screen offers Use a test account.
`LiveUITests` runs against it when `TEST_RUNNER_CLPR_LIVE` is `local`.

## Accounts

`Session` says who is signed in. Wrap anything that needs an account in
`session.perform`: it asks people to sign in first and then carries on.
`APIClient` adds the access token and refreshes it; `Credentials` keeps the
tokens in the Keychain, on this device only. [Sign-in for the native
apps](../../docs/product/native-sign-in.md) describes the exchange.

Released builds sign in through the system's browser, which can only return to an
app with associated domains. That needs a paid Apple membership, so debug
builds show Twitch's page inside the app instead.

## Playback

`TwitchPlayer` loads Twitch's clip embed in a web view, only after someone taps
Play. Twitch requires at least 400 by 300 points and nothing drawn over its
player, so phones narrower than 400 points play in landscape only. Every clip
also has a Watch on Twitch link.

Twitch's player doesn't say when a clip ends. A queue or playlist therefore
starts the next clip once the length of the current one has passed, and the watch
history records how long the player was open.

## Library

Saved clips, playlists, smart playlists, the queue and the watch history live on
the server. Screens show a change at once and take it back if the request fails.
After a change, call `session.changed` with the part of the library it affects,
and the screens that show it load again.

## Moderation

Accounts with the moderator or admin role get a Moderation row on the You tab,
with the review queue, reports, submissions, clips, comments, people, moderators
and the audit log. The app only hides what a role can't use; the API decides.
The website asks for two-factor sign-in for these tools, and the app says so when
the API refuses for that reason. Removing a clip or a comment can't be undone.

## Help, reports and privacy

Rules, guides and the privacy policy open on clpr.tv; messages to us, reports and
blocks are sent from the app. If the app starts sending something new, update
`HelpView`, `PrivacyInfo.xcprivacy` and the website's privacy page together.

## Signing

Builds are unsigned. The bundle identifier `tv.clpr.app` is not registered with
Apple yet.
