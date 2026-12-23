# clpr for iOS

SwiftUI app for iOS 18 and later. It shows the ranked clip feed from the public
API, searches clips by text or by what was said in them, lets you browse by
countdown, playlist, creator, category and topic, and plays clips in Twitch's own player.
None of that needs an account. [Roadmap #1436](https://github.com/subculture-collective/clpr/issues/1436)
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

## Submitting

`App/Submit` sends a clip's address or a video from the photo picker, and lists
your submissions. The unfinished link draft is kept in `UserDefaults`. Links are
pasted with the system's paste button. There is no share extension yet: it needs
an app group and signing.

## Settings

`App/Account` also holds privacy and countdown settings, two-step sign-in,
statistics and interests. The setup key and backup codes are never saved by the
app: they are hidden in the app switcher, and copying them keeps them on this
device for two minutes. Interests are offered once after a plain sign-in, not
after the test account button. Deleting an account and exporting data go through
privacy@clpr.tv, as on the website.

## Playback

`TwitchPlayer` loads Twitch's clip embed in a web view, only after someone taps
Play. Twitch requires at least 400 by 300 points and nothing drawn over its
player, so phones narrower than 400 points play in landscape only. Every clip
also has a Watch on Twitch link.

## Help, reports and privacy

Contact, privacy and Report this clip open pages on clpr.tv. If the app starts sending something new, update
`HelpView`, `PrivacyInfo.xcprivacy` and the website's privacy page together.

## Signing

Builds are unsigned. The bundle identifier `tv.clpr.app` is not registered with
Apple yet.
