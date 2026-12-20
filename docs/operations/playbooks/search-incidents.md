# Search incident response

Owner: on-call engineer. Search is optional only when the launch feature
inventory says so; otherwise a complete loss of search is release-blocking.

## High latency

Check OpenSearch cluster health, request p95/p99, database fallback latency,
connection saturation, and recent index or mapping changes. Keep fallback
queries bounded by the database statement timeout. Disable semantic ranking
before disabling basic search when that restores a truthful degraded result.

## Zero results

Compare a known fixture through OpenSearch and the database fallback. Check
index document count, alias target, ingestion lag, filters, and feature flags.
Do not return an empty success when both providers failed; surface the defined
service-unavailable response.

## Index behind the database

The API keeps the index current. `search_index_sync` adds new clips and removes
hidden or removed ones every two minutes. `search_index_sweep` rewrites every
clip, user, tag and category at startup and every three hours, and removes
entries the database no longer has. A sweep of 120,000 clips took two minutes in
testing.

The release alerts `stale_search_index_sync`, `stale_search_index_sweep` and the
matching `repeated_failure_` alerts mean those writes are failing. Read the API
log for "Updating the search index failed". Common causes are an unreachable
OpenSearch, or a disk above 95% full, which makes OpenSearch refuse writes. Once
the cause is fixed the next run catches up by itself. If OpenSearch was down when
the API started, restart the API.

To compare counts, each index should be close to its table:

```sql
SELECT COUNT(*) FROM clips WHERE NOT is_removed AND NOT is_hidden AND NOT dmca_removed;
```

## Embedding failures

Check embedding queue lag, provider errors, rate limits, model/version drift,
and dead-lettered jobs. Pause new embedding work if the queue is growing
without bound. Keyword search must remain independent of embedding health.

## Search failover

Block OpenSearch in staging, run the search smoke fixture, and verify bounded
database fallback, explicit degraded telemetry, and recovery after OpenSearch
returns. Record failover and recovery times plus the candidate image digest.
