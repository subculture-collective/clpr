# clpr for Android

Kotlin and Jetpack Compose app for Android 8 (API 26) and later. It shows the
ranked clip feed from the public API, searches clips by text or by what was said
in them, browses creators, topics, Twitch categories and countdowns, and plays
clips in Twitch's own player, all without an account.
[Epic #1439](https://github.com/subculture-collective/clpr/issues/1439) lists
what comes next.

## Build and test

You need JDK 21, Task and the Android SDK, with `ANDROID_HOME` set to its folder
and its licences accepted. Gradle downloads the SDK parts it needs. From the
repository root:

```bash
task mobile:android:verify   # build, unit tests and lint
task mobile:android:ui       # UI tests, including accessibility checks
```

The UI tests start their own emulator, which needs hardware virtualization (KVM
on Linux). To also check the feed against the live API, run
`task mobile:android:ui -- -Pandroid.testInstrumentationRunnerArguments.live=1`.

`API_BASE_URL` in `app/build.gradle.kts` sets the API address; the default is
production, and the app only sends GET requests. Tests read the shared responses
in [`docs/openapi/mobile`](../../docs/openapi/mobile/index.md), which the iOS app
is tested with too.

## Playback

`TwitchPlayer` loads Twitch's clip embed in a web view, only after someone taps
Play. Twitch requires at least 400 by 300 dp and nothing drawn over its player,
so phones narrower than 400 dp play in landscape only. Every clip also has a
Watch on Twitch button.

`MainActivity` handles rotation itself, so a playing clip doesn't restart.

## Links

Links to clips and playlists on clpr.tv, `/clip/<UUID>` and `/playlists/<UUID>`,
open in the app. `Links.kt` and the intent filter in the manifest hold the same
list; every other page stays in the browser. Android trusts the app with these
links because
[`assetlinks.json`](../../frontend/public/.well-known/assetlinks.json) on clpr.tv
names its release certificate. A debug build has another certificate, so allow it
by hand:

```bash
adb shell pm set-app-links --package tv.clpr.app 1 clpr.tv
```

## Signing

Only debug builds are set up. There is no release key yet, and the app ID
`tv.clpr.app` is not registered with Google.
