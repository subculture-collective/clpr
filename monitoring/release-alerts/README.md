# CLPR release alert evaluator

This is the executable alert path for issue #1513 for installations without a Prometheus server. It polls the private API metrics endpoint and the independent
countdown-media metrics endpoint every minute, preserves a small state file and
writes firing and resolved alert events to a local outbox. Ntfy delivery is
disabled by default. Supplying `--ntfy-url` enables plain-text posts to an ntfy
endpoint. Use its token-file option when the server requires authentication.

It evaluates an API one-hour rolling 5xx ratio above 5% for ten minutes,
repeated API starts, stale or repeatedly failing
trending, hot-score, tag-promotion, engagement-publish and search-index jobs, countdown
worker freshness and missed countdown editions. A failed API or countdown scrape becomes
its own alert and retains related active alerts until that endpoint recovers.
Repeated job failures accumulate until the next successful job run. After an API
restart, a job is stale only once its usual window has passed since the restart. A separate Kuma push monitor can detect when successful evaluations stop.

## Local verification

```bash
python3 monitoring/release-alerts/test_check.py
```

The test hosts synthetic API, countdown and ntfy receivers locally. It verifies
the one-hour 5xx ratio firing only after ten sustained synthetic minutes, then
recovery events for 5xx, restart, countdown and endpoint-failure
conditions, including the optional plain-text ntfy payload. The tests contact only loopback receivers.

## Host installation

Run the checker under a dedicated `clpr-monitor` system account on a host
that can access both private endpoints. Install `check.py` at
`/usr/local/lib/clpr-monitoring/check.py` and both units under `/etc/systemd/system`.
Set `CLPR_API_METRICS_URL`, `CLPR_COUNTDOWN_METRICS_URL` and
`CLPR_OPERATIONAL_TOKEN_FILE` in `/etc/clpr-monitoring/release-alerts.env`.
Keep the environment file private to root and make the token file readable
only by the service account. The countdown endpoint uses `/metrics`. The metrics URL must use
the existing private API address and `/internal/operations/metrics`. It needs
the operational bearer token, which stays outside the repository. After checking the API has emitted the new `engagement_publish` metric,
run `systemctl daemon-reload` and `systemctl enable --now clpr-release-alerts.timer`.
Inspect the outbox in `/var/lib/clpr-monitoring` and check that the timer
updates the state file. To stop future checks, run
`systemctl disable --now clpr-release-alerts.timer`.

The service unit intentionally does not enable ntfy delivery or Kuma heartbeats. To enable either,
add an approved systemd drop-in with `--ntfy-url` and, if needed,
`--ntfy-token-file`, or `--kuma-heartbeat-url-file`. The heartbeat URL file is
also a secret and is read only after both endpoint checks succeed. Do not put
either secret in this repository. The checker
refuses HTTP redirects so an operational token is never carried to a redirected
metrics host.

Before enabling `--ntfy-url`, perform the local test above, then validate the
actual ntfy topic and its token out of band. The checker posts both firing and
resolved events. Test the independent heartbeat by stopping the timer in staging, waiting
for the missed check and restarting it. Confirm delivery and recovery before
relying on the alerts. Prometheus rules in the adjacent directory are reference
fixtures for CI and do not provide coverage by themselves.
