# clpr for Android

Kotlin and Jetpack Compose app for Android 8 (API 26) and later. Without an account,
people can:

- watch the website's clip feeds with their sorts and filters, in Twitch's own player
- search clips, creators, categories and tags, or what was said in a clip
- browse countdowns, playlists, collections, creators, categories, topics, tags and
  leaderboards
- read the comments on a clip and the profiles of the people who wrote them
- put the day's top clip on the home screen, as a widget that updates every hour

With an account, they can also:

- follow people, creators, categories and collections, and see a feed of what they
  follow
- vote, comment, save clips, keep a queue and see what they watched
- build playlists, or have them made by rules
- submit clips from an address or a video, and see what became of them
- edit their profile and read their notifications (there are no push notifications yet)
- report clips, comments and accounts, and block people
- as a creator, rename and hide their clips, read their analytics, and manage
  countdown results and clip packs
- as a streamer, run a clip room for clips that chat posts, and, as a developer,
  set up webhooks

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
production. Tests read the shared responses in
[`docs/openapi/mobile`](../../docs/openapi/mobile/index.md), which the iOS app is
tested with too.

Don't try features that need an account against production. `scripts/mobile-backend.sh up`
starts a disposable API with made-up accounts and real public clips. Point a debug
build at it, and the sign-in screen offers Use a test account:

```bash
./gradlew installDebug -PclprApi=http://10.0.2.2:18188/api/v1
```

`task mobile:android:ui -- -PclprApi=http://10.0.2.2:18188/api/v1 -Pandroid.testInstrumentationRunnerArguments.live=local`
runs the tests that use it.

## Accounts

`Session` says who is signed in. Wrap anything that needs an account in
`session.perform`: it asks people to sign in first and then carries on.
`ApiClient` adds the access token and refreshes it; `KeystoreStore` keeps the
tokens encrypted on this device and out of backups. [Sign-in for the native
apps](../../docs/product/native-sign-in.md) describes the exchange.

Twitch's page opens in the phone's browser and returns to
`https://clpr.tv/app/signed-in`. Android only allows that for the release
certificate, so sign in with Twitch works in release builds, not debug ones.

## Comments

An unsent comment is kept in preferences, one for each clip and one for each reply,
until it is sent or cleared.

## Submitting

`SubmitScreen` sends a clip's address or a video from the photo picker, and
`SubmissionsScreen` lists your submissions. A link shared from another app as text
(`ACTION_SEND`) opens in the same form, where you check it before sending; a page
of clpr.tv opens as a link would. The unfinished link draft stays on the device.

## Settings

The You tab leads to privacy and countdown settings, two-step sign-in,
statistics and interests. The setup key and backup codes are never saved by the
app: screenshots are blocked while they show, and copies are marked sensitive.
Interests are offered once after a plain sign-in, not after the test account
button. Deleting an account and exporting data go through privacy@clpr.tv, as on
the website.

## Playback

`TwitchPlayer` loads Twitch's clip embed in a web view, only after someone taps
Play. Twitch requires at least 400 by 300 dp and nothing drawn over its player,
so phones narrower than 400 dp play in landscape only. Every clip from another
site has a button that opens it there, and that button is the only way to watch
a clip from a site other than Twitch.

`UploadedPlayer` plays videos that people uploaded to CLPR, with ExoPlayer. It
works in portrait, shows captions, continues where you stopped, and records the
place every 30 seconds and when you pause.

`MainActivity` handles rotation itself, so a playing clip doesn't restart.

Twitch's player doesn't say when a clip ends. A queue or playlist therefore
starts the next clip once the length of the current one has passed, and the watch
history records how long the player was open. An uploaded clip does say when it
ends.

## Library

Saved clips, playlists, smart playlists, the queue and the watch history live on
the server. Screens show a change at once and take it back if the request fails.
After a change, call `session.changed` with the part of the library it affects,
and the screens that show it load again.

## Creator tools

The You tab shows "Creator tools" to accounts with a Twitch ID and to moderators
and admins. The dashboard manages the clips credited to a creator; countdown
settings and clip packs appear only on your own. A creator's page has a Manage
button for those who may use it. Analytics are found by the creator's name, and
their charts are drawn on a Canvas with the same figures in words.

The clip room follows the server over a WebSocket, which closes in the
background; while it is down the room reads itself again with growing pauses.
Allowing the Twitch bot happens on clpr.tv. The disposable API's test accounts
can't open a room, as their names are not Twitch channel names. A webhook's
secret is shown once and is not stored or logged.

## Moderation

Accounts with the moderator or admin role get a Moderation row on the You tab,
with the review queue, reports, submissions, clips, comments, people, moderators
and the audit log, then analytics, curated collections, playlist automation,
countdowns, topics, tags, sync and webhook failures. The API reference stays on
the website. The app only hides what a role can't use; the API decides. The
website asks for two-factor sign-in for these tools, and the app says so when the
API refuses for that reason. Removing a clip or a comment can't be undone.

## Links

clpr.tv links to a clip, playlist, profile, creator, topic, tag, featured list or
countdown open in the app, and so does the address that sign-in returns to.
`Links.kt`, `TwitchSignIn` and the intent filter in the manifest hold the same
list; every other page stays in the browser. Android trusts the app with these
links because
[`assetlinks.json`](../../frontend/public/.well-known/assetlinks.json) on clpr.tv
names its release certificate. A debug build has another certificate, so allow it
by hand:

```bash
adb shell pm set-app-links --package tv.clpr.app 1 clpr.tv
```

## Test builds

```bash
task mobile:android:release   # app/build/outputs/apk/release/app-release.apk
```

Raise `versionCode` in `app/build.gradle.kts` for every build you hand out;
Android refuses to install an older one over a newer one. Release builds shrink
the code, which debug builds and the UI tests don't, so open every screen of the
APK before sharing it.

Testers open the APK on their phone and allow their browser to install apps. To
withdraw a build, delete the file from where it is shared and ask testers to
uninstall it. There is no automatic update.

## Signing

The app ID is `tv.clpr.app`. The release key, made on December 21, 2026, belongs
to SUBCULT and lives on the development host in `~/.config/clpr-android`, with a copy
encrypted to the fleet recovery key on the development host and on the production server. It is never committed,
and CI doesn't have it. Losing it would mean every tester has to uninstall the
app before the next build. Its certificate's SHA-256 fingerprint is in
`assetlinks.json`.

The build reads `signing.properties` there, or the file that
`CLPR_ANDROID_SIGNING` names: `storeFile`, `storePassword`, `keyAlias` and
`keyPassword`. Without it the APK comes out unsigned and Android won't install it.

The app isn't registered with Google, which is a later decision. From 2027 Google
plans to block apps from unregistered developers on most Android phones, unless
the phone's owner turns on an advanced setting that takes a day.
[Registering](https://developer.android.com/developer-verification/guides) costs
$25 with proof of identity, or nothing for up to 20 devices. In Brazil, Indonesia,
Singapore and Thailand this already applies.
