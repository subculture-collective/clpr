# Private staging rehearsal

Run from a reviewed checkout with Docker, Git, OpenSSL, the PostgreSQL build of
golang-migrate and at least 8 GiB free for the workspace. Allow additional
space for Docker layers. The default is the local `origin/main` ref. Fetch it
first to qualify the latest main revision. Set `STAGING_SOURCE_REF` to
`HEAD` or a full local commit SHA to choose another revision.

```bash
bash scripts/staging/launch.sh --dry-run
TARGET_ENVIRONMENT=staging ALLOW_PRIVATE_STAGING=true \
  bash scripts/staging/launch.sh --execute
```

The runner archives the chosen commit and builds both production Dockerfiles.
The launcher, gateway and smoke checks come from the current checkout. Image
builds need network access to fetch dependencies. At runtime the site uses an
internal Docker network without published ports. A private gateway serves the
web and API paths from one origin. The containers use their own PostgreSQL 17,
Redis and OpenSearch instances with disposable data. A loopback Twitch fixture
runs beside the API. No production data, secrets or external delivery services
are used. Never expose this stack to other users. Test mode deliberately allows
sign-in as a synthetic account.

After migrations, 480 test accounts and 120,000 clips are loaded. The checks
compare the web revision to the selected commit, reject degraded dependencies,
match the feed to a clip detail response, request the clip page, confirm both
admin and member roles, and submit a clip through the test provider.
The runner removes its own containers, volumes, network, tags and scratch
directory on exit. For concurrent runs use distinct `STAGING_RUN_ID` values.
The guard tests simulate collisions and failed builds without a Docker daemon.

```bash
bash scripts/staging/test-launch.sh
```

This rehearsal does not verify a signed release image, browser playback, real
Twitch authorization, external delivery or production capacity. Run protected
browser journeys, load profiles and rollback drills separately against the final
candidate.
