# Service level objectives

Use the API boundary and a rolling 30-day window, including maintenance.
The time budgets below are equivalent downtime at a uniform request rate.
Use request counts for actual error-budget consumption.

| Journey | Route matcher | Availability | p95 latency | 30-day error budget |
|---|---|---:|---:|---:|
| Authentication | `/api/v1/auth/.*` | 99.5% | 500 ms | 3 h 36 m |
| Feed | `/api/v1/feeds?(/.*)?` | 99.5% | 500 ms | 3 h 36 m |
| Search | `/api/v1/search(/.*)?` | 99.5% | 750 ms | 3 h 36 m |
| Clip detail | `/api/v1/clips/[^/]+` | 99.5% | 500 ms | 3 h 36 m |
| Submission | `/api/v1/submissions(/.*)?` | 99.0% | 1 s | 7 h 12 m |
| Moderation | `/api/v1/(admin/)?moderation(/.*)?` | 99.0% | 1 s | 7 h 12 m |

## Measure each journey

Use the private API endpoint `/internal/operations/metrics`. The
[HTTP middleware](../../backend/internal/middleware/metrics_middleware.go)
labels both series by method and route template (`path`). Match the complete
path for each row, including route parameters such as `:id`. Keep raw paths
and authentication material out of reports.

- **Availability** equals one minus the increase in `http_requests_total`
  for 5xx statuses divided by the increase for all statuses in the same
  journey. Account for counter resets before summing. Report missing samples
  or no traffic as unknown. Expected 4xx responses count as handled requests.
  Check unexpected denials and actual playback separately.
- **Latency** uses the changes in `http_request_duration_seconds_bucket`
  grouped by journey and upper bound. Estimate the 95th percentile from the
  combined histogram. The 750 ms search objective falls between the 500 ms
  and 1 s buckets. Record that uncertainty when it affects a decision.
- **Error budget** uses the fraction of failed requests divided by the
  allowed failure fraction. A 0.25% failure rate consumes half the budget for
  a 99.5% objective.

The [release checker](../../monitoring/release-alerts/README.md) retains a
short history of aggregate request counts. It cannot reconstruct 30 days of
per-route latency or availability. Report gaps until you have continuous
samples covering the window. A staging load test measures the test run only.

## Error correlation contract

Every API response includes `X-Request-ID`. Every `4xx` or `5xx` response also
includes a stable, user-safe `X-Error-Code`; handlers may set a more specific
domain code before writing the response. The default codes distinguish invalid
requests, authentication, authorization, missing resources, conflicts, payload
limits, rate limits, internal failures, unavailable services, and upstream
failures/timeouts. CORS exposes both headers to the web client. Operators group
errors by route and `X-Error-Code`, then use `X-Request-ID` to correlate the
specific request with traces and redacted logs.

## Release policy

- Page when the 1-hour error ratio is above 5% or p95 latency is above twice
  the journey target for 10 minutes.
- Create a ticket when the 6-hour error ratio exhausts more than 10% of the
  monthly budget.
- Freeze risky releases when a journey has consumed 75% of its monthly error
  budget. Only reliability fixes and approved emergency changes may ship.
- The release lead records the current 30-day SLO values in the candidate
  checklist. Missing telemetry is a no-go, not a passing value.

Check [production health](runbook.md) and follow the
[SLO breach playbook](playbooks/slo-breach-response.md). Verify delivery and
resolution with a real receiver before relying on automated pages. The old
Prometheus rules remain CI fixtures.
