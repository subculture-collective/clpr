---
title: "Check a nightly PostgreSQL backup"
summary: "Rehearse a restore on the recovery host and compare it with the original archive."
tags: ["operations", "recovery"]
area: "operations"
status: "stable"
owner: "team-ops"
version: "1.0"
last_reviewed: 2026-12-18
---

# Check a nightly PostgreSQL backup

Run this drill on the private recovery host. It reads the latest nightly custom-format dump and starts a fresh PostgreSQL 17 container with pgvector, networking disabled and a new data directory. It reads no database credentials and never connects to a live database. Keep results in the private service journal.

## Run once

Use a trusted backup directory with UTC snapshot names such as `20261218T101324Z`. Each snapshot needs `clpr_db.dump` and a `SHA256SUMS` entry for that file. The account running the drill needs local Docker access, permission to read the archive and permission to clean up PostgreSQL-owned files. Use a root-owned scratch directory with mode 0700 on the recovery disk. Keep at least 100 GiB free.

From the repository root on that host, provision the pinned image and run the drill.

```bash
sudo docker pull pgvector/pgvector@sha256:7d0a41464797aeb9862dfdc0bbf1526b82cfd324cdd8036df19e3545f4a9ccb8
sudo install -d -m 0700 /srv/recovery/restore-drills
sudo bash scripts/check-nightly-restore.sh /srv/recovery/backups/clpr-postgres /srv/recovery/restore-drills
```

The script rejects incomplete snapshots, missing or mismatched checksums, future timestamps and backups at least 36 hours old. It warns at 8 GiB and stops at the 10 GiB limit. Investigate growth before retention or storage limits prevent a new backup.

A pass requires matching counts for users, clips, submissions, playlists and votes, one matching clean migration version and no invalid indexes. The comparison reads COPY records directly from the archive. Live counts can change during the drill. No migrations run against the restored copy.

Record the snapshot age, compressed bytes, database restore time and total elapsed time. A successful nightly check can still miss the release target of a 15-minute recovery point. The protected release drill separately requires candidate migrations and application smoke testing within one hour.

## Schedule and recovery

After the manual drill passes, install the units on the recovery host. The timer runs on Sundays between 12:00 and 12:10 UTC. It catches up after downtime. A lock prevents concurrent runs against the same scratch directory.

```bash
sudo install -m 0755 scripts/check-nightly-restore.sh /usr/local/sbin/clpr-check-nightly-restore
sudo install -m 0644 deploy/clpr-nightly-restore.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now clpr-nightly-restore.timer
sudo systemctl list-timers clpr-nightly-restore.timer
sudo journalctl -u clpr-nightly-restore.service -n 25
```

A failed unit warrants investigation even if yesterday's backup passed. Check the latest snapshot and disk space first. If a host shutdown interrupted cleanup, identify the stopped drill container by its scratch mount and confirm no running drill uses that directory before removing its disposable data. Leave the backup tree untouched. To pause further checks, run `sudo systemctl disable --now clpr-nightly-restore.timer`. This leaves the backup job and any active drill alone.
