---
title: "Production operations"
summary: "Check the public site, isolate a dependency failure, restart one service and recover a release."
tags: ["operations", "runbook", "ops"]
area: "operations"
status: "stable"
owner: "team-ops"
version: "2.0"
last_reviewed: 2026-12-19
aliases: ["runbook", "ops procedures"]
---

# Production operations

Start with the public checks. Record the UTC incident window, affected route,
HTTP status, request ID and last known good revision. Pause any active rollout
while you identify the failure. Keep logs, customer data, access details and
release receipts in the private incident record.

## Check what visitors see

Run these from outside the application host. A good result includes a full
commit ID, a nonempty feed and a worker served with `no-cache`. Check an
affected page separately. A healthy homepage can mask a failed API.

```sh
curl -fsS --max-time 15 -A 'Mozilla/5.0 CLPR-Release/1.0' "https://clpr.tv/build-info.json?t=$(date +%s)" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["source_commit"])'
curl -fsS --max-time 15 -A 'Mozilla/5.0 CLPR-Release/1.0' 'https://clpr.tv/api/v1/clips?limit=1' |
  python3 -c 'import json,sys; print(len(json.load(sys.stdin)["data"]))'
curl -fsSI --max-time 15 -A 'Mozilla/5.0 CLPR-Release/1.0' https://clpr.tv/sw.js |
  grep -iE '^HTTP/|^cache-control:|^cf-cache-status:'
```

## Check the host

Use the application host from the private inventory. The web image can advance
independently of the API, crawler and countdown worker. Compare the web revision
with the public marker and the native images with the signed release receipt.

```sh
date -u
df -h
for service in clpr-frontend clpr-backend clpr-crawler clpr-countdown-media; do
  docker inspect --format '{{.Name}} {{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}} restarts={{.RestartCount}} {{index .Config.Labels "org.opencontainers.image.revision"}}' "$service"
done
docker exec clpr-backend wget -qO- http://127.0.0.1:8080/health/live
docker exec clpr-backend wget -qO- http://127.0.0.1:8080/health/ready
systemctl is-active clpr-release-alerts.timer
systemctl show -p Result -p ExecMainStatus -p ExecMainExitTimestamp clpr-release-alerts.service
```

Expect `alive`, then `ready` with an empty `degraded_dependencies` array.
The crawler has no container health probe. Check its latest completed cycle
and the count of missed broadcasters against its previous cycle. For the
[countdown worker](runbooks/countdowns.md), check the last run and edition
deadline. A running container alone proves neither job has finished.

The [alert checker](../../monitoring/release-alerts/README.md) runs every minute.
Check the last service completion even if the timer is active. A stale or failed
evaluation needs investigation. Check the private outbox and confirm delivery
at the configured receiver. Local events alone cannot page anyone.

## Read logs and check data freshness

Set `CLPR_POSTGRES_CONTAINER` from the private inventory before running these
checks. Use bounded counts before opening individual records in a private console.
Avoid copying raw logs or a full container inspection into an issue.

```sh
docker logs --since 15m clpr-backend 2>&1 | grep -cE '57014|context deadline exceeded'
docker exec "${CLPR_POSTGRES_CONTAINER:?select the CLPR database container}" pg_isready -U clpr -d clpr_db
docker exec "${CLPR_POSTGRES_CONTAINER:?select the CLPR database container}" psql -X -v ON_ERROR_STOP=1 -U clpr -d clpr_db \
  -c 'SELECT version, dirty FROM schema_migrations' \
  -c 'SELECT max(published_at), now() - max(published_at) AS age FROM engagement_generations'
```

A zero grep count exits with status 1. Check that Docker can read the logs
before interpreting a zero. Compare the schema to the admitted release.
A dirty ledger requires migration review. Check publication age alongside
`job_execution_total` and `job_last_success_timestamp_seconds` for
`engagement_publish`. A scheduler check can succeed without publishing a new
generation. Investigate growing age, repeated failures or SQLSTATE 57014.

## Isolate the failure

| Symptom | Next action | Recovery check |
| --- | --- | --- |
| Public marker differs from the local web image | Check delivery and edge cache headers. Compare the served HTML and asset hashes with the accepted image. | Repeat with uncached marker queries and an existing browser profile. |
| Redis appears in the degraded list | Check the shared cache service, private network, memory pressure and credential binding. Public reads can continue. Expect temporary failures on sign-in and protected writes. Avoid flushing shared keys or disabling limiters. | The degraded entry clears. Test a new session and a protected action with an authorized test account. |
| Search degrades | Check OpenSearch connectivity and resource pressure. The API can fall back to PostgreSQL when search is unavailable at startup. | Confirm a known query returns the expected clip and check database load. |
| Readiness returns 503 or PostgreSQL rejects connections | Check disk, connection pressure and PostgreSQL health with the database operator. Stop writes before data recovery. Keep the shared database running while diagnosing the CLPR client. | Readiness passes, the ledger is clean and representative reads succeed. |

## Capacity and disk pressure

Check the filesystem that holds the affected volume as well as the root
filesystem. Compare current CPU and memory use with the container limits.

```sh
docker stats --no-stream clpr-backend clpr-frontend clpr-crawler clpr-countdown-media
docker system df
```

Pause optional imports or renders if the host is saturated. Confirm available
space with the storage operator before another build or restore. Keep signed
rollback images, database files and backups intact. Recheck the affected
journey and latency after pressure falls.

## Restart one service

After capturing evidence, restart only the affected application container if
its dependencies and configuration are healthy. For an unresponsive API, allow
a graceful drain and then repeat the host and public checks.

```sh
docker restart --time 30 clpr-backend
```

For a web-only fault, use `clpr-frontend` instead. Check for in-flight work
before restarting either worker. Repeated crashes after a release call for
rollback review. A restart reuses the same image and configuration.

## Roll back or restore

1. Identify the last healthy signed image and its private admission receipt.
   Check compatibility with the current database before changing traffic.
2. For web-only failure, check the receiver's automatic rollback result.
   If recovery is still needed, use the host's restricted release procedure
   with the retained image and matching admission files. Compare the marker,
   assets, service worker and unchanged native container start times.
3. For a paired failure, use the approved host driver's `rollback` and
   `verify-rollback` phases in the [paired release procedure](../../release-evidence/README.md).
   The repository probe is read-only. If the driver is unavailable, the
   release operator must use the previous private manifests and admission
   files. Leave compatible additive migrations in place.
4. If data is damaged, preserve the failed database and check the last good
   snapshot time against the incident. Follow the [isolated restore drill](nightly-restore.md)
   on the recovery host. Compare counts, indexes and ledger. Reapply any
   verified account closures since the snapshot before opening access.
   Confirm the loss window and obtain recovery approval before switching the
   application to the recovered database. The drill never changes production.
5. Repeat the checks above, verify the affected user journey, and confirm
   alert recovery. Record the restored revision, elapsed time, data loss
   window and remaining gaps against the [service objectives](slos.md).
