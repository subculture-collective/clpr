# clpr for iOS

SwiftUI app for iOS 18 and later. Without an account, people can:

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

## Comments

An unsent comment is kept in `UserDefaults`, one for each clip and one for each reply,
until it is sent or cleared.

## Submitting

`App/Submit` sends a clip's address or a video from the photo picker, and lists
your submissions. The unfinished link draft is kept in `UserDefaults`. Links are
pasted with the system's paste button.

`Share` puts clpr in other apps' share sheets. It opens the app with what was
shared: a page of clpr.tv opens in the app, and any other link starts a
submission to review. iOS has no documented way for a share extension to open its
app, so this uses the application object in the responder chain. If that stops
working, the extension copies the link and says where to paste it.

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
from another site has a button that opens it there, and that button is the only
way to watch a clip from a site other than Twitch.

`UploadedPlayer` plays videos that people uploaded to CLPR, with AVKit. It works
in portrait, shows captions, continues where you stopped, and records the place
every 30 seconds and when you pause.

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
their charts are Swift Charts with the same figures in words.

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

## Help, reports and privacy

Rules, guides and the privacy policy open on clpr.tv; messages to us, reports and
blocks are sent from the app. If the app starts sending something new, update
`HelpView`, `PrivacyInfo.xcprivacy` and the website's privacy page together.

## Signing

Builds are unsigned. The bundle identifier `tv.clpr.app` is not registered with
Apple yet.
