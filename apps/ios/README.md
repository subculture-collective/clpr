# clpr for iOS

SwiftUI app for iOS 18 and later. It shows the ranked clip feed from the public
API, searches clips by text or by what was said in them, lets you browse by
countdown, playlist, creator, category and topic, and plays clips in Twitch's own player,
without an account. [Roadmap #1436](https://github.com/subculture-collective/clpr/issues/1436)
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
production, and the app only sends GET requests. Tests read the shared responses in
[`docs/openapi/mobile`](../../docs/openapi/mobile/index.md).

## Playback

`TwitchPlayer` loads Twitch's clip embed in a web view, only after someone taps
Play. Twitch requires at least 400 by 300 points and nothing drawn over its
player, so phones narrower than 400 points play in landscape only. Every clip
also has a Watch on Twitch link.

## Help, reports and privacy

Contact, privacy and Report this clip open pages on clpr.tv, so the app itself
collects no contact details. If the app starts sending something new, update
`HelpView`, `PrivacyInfo.xcprivacy` and the website's privacy page together.

## Signing

Builds are unsigned. The bundle identifier `tv.clpr.app` is not registered with
Apple yet.
