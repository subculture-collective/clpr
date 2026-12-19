---
title: "Operations"
summary: "Production operations procedures, monitoring, and security."
tags: ["operations", "hub", "index"]
area: "operations"
status: "stable"
owner: "team-ops"
version: "1.0"
last_reviewed: 2026-12-19
aliases: ["ops hub"]
---

# Operations

Start with the [production runbook](runbook.md) for public checks, service
health, logs, restarts, dependency failures, rollback and recovery. Use the
private inventory for host access and escalation contacts.

## Release and recovery

- [Signed frontend delivery and paired native releases](../../release-evidence/README.md)
- [Nightly database restore drill](nightly-restore.md)
- [Private staging](../../scripts/staging/README.md)
- [Service objectives and measurement gaps](slos.md)
- [Release alert checker](../../monitoring/release-alerts/README.md)
- [Respond to an objective breach](playbooks/slo-breach-response.md)

## Service guides

- [Countdown production and publishing](runbooks/countdowns.md)
- [Verified account requests](../../backend/cmd/account-request/README.md)
- [Multi-factor authentication](mfa-admin-guide.md)
- [Query limits](query-limits.md)
- [Webhook replay](webhook-dlq-replay-runbook.md)
- [Moderation and other reference guides](runbooks/README.md)

Historical cluster, alerting and deployment documents describe previous
designs. Use the production runbook for host commands and the current
release procedure for every rollback.
