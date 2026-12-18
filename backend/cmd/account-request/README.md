# Handling a verified account request

This operator tool prepares a private database export or closes one account. The public deletion and export endpoints stay disabled. A successful local transaction still leaves provider work and a review of retained records. Keep the case open until those checks pass.

## Verify and prepare

1. Record a private case reference in the monitored support queue. Ask the requester to sign in again with the linked Twitch account. Bind the authenticated account UUID and Twitch user ID to the case through an authenticated support channel. Never accept an emailed ID, public profile, token, password or matching email alone as proof. Escalate disputes, inaccessible accounts and unclaimed profiles.
2. Use a dedicated operator environment and a trusted database profile. Set the standard PostgreSQL connection variables for pgx. Use a protected password file and verified TLS for remote connections. Keep the export outside the checkout in a private directory. The expected database name is checked against the server.
3. Confirm the approved scope, record the retention exceptions and resolve disputed ownership before any write. Review the request with the responsible operator. Use a recent verified recovery point. Pause account writes and relevant workers during closure so a concurrent request cannot recreate data.
4. From the backend directory, enter the independently verified identifiers and inspect the plan. The default action is read-only. The report contains counts, including the user row, and names blocking tables. It counts the rows directly selected by each operation. Cascades and trigger side effects are excluded.

```bash
read -r -p 'Expected database name ' expected_db
read -r -p 'Verified account UUID ' account
read -r -p 'Verified Twitch user ID ' twitch
args=(-database "$expected_db" -user "$account" -twitch "$twitch")
go run ./cmd/account-request "${args[@]}"
```

## Export

For access requests, use a new path in an encrypted operator directory. The command streams an allowlist of the subject's fields from a single read-only snapshot to a mode 0600 file. It refuses to overwrite an existing destination. Each line of the resulting JSON Lines file has a section and a data object.

```bash
read -r -p 'New private JSON Lines file ' archive
go run ./cmd/account-request "${args[@]}" -action export -output "$archive"
```

Review the output for references to others in the requester's own free text. The allowlist excludes reusable credentials, inbound messages, third-party replies and staff-only notes. It is a starting point for access review. Inspect excluded categories and outside services separately, including correspondence without an account ID. Deliver the reviewed result through an expiring authenticated channel and remove temporary files. Do not attach it to an issue or ordinary email.

## Close the local account

Resolve every entry under `resolve_first`. Transfer ownership with both parties' agreement or settle the resource separately. Check administrator authority, bans, creator credentials, shared media, pending submissions, public lists, active billing and outstanding exports. Decide separately whether to preserve moderation and suppression records. Confirm that external grants and deliveries are stopped before removing the local credentials needed to identify them.

Only for a verified, approved erasure request, after checking the plan again, run the separate write action.

```bash
go run ./cmd/account-request "${args[@]}" -action erase -confirm-erasure
```

The command checks the target again under a lock and commits the changes together. It keeps a disabled account with a random username, no Twitch link and the same internal UUID. Existing application access tokens are denied by the normal banned-user check. A second request using the former identity fails. Never reactivate this record or use a direct user deletion as a shortcut. Confirm that the old session and refresh fail, unrelated replies remain visible and the former contact details are absent. After an error or lost connection, inspect account state and the case record before retrying. A failure before commit rolls back all database changes. Provider actions are independent.

## Retention review

[The inventory](inventory.tsv) lists each public base table and its direct user foreign keys. The integration suite compares the list with the migrated schema. This check cannot identify personal data in arbitrary payloads. Use the following proposed treatments when reviewing the case.

| Treatment | Database behavior and reason |
| --- | --- |
| remove | Delete the subject's rows because the closed account no longer needs them. Remove both directions of follows and blocks. Attribution columns such as invited_by or awarded_by on someone else's records still reference the disabled UUID. |
| redact | Keep thread and moderation relationships. Replace authored comment and discussion text, remove local profile identifiers, detach submitter links and strip selected private fields from submissions, notifications, chat and MFA history. Independently check media, titles, metadata and quoted text. |
| resolve | Require separate ownership, billing or file handling first. The command removes eligible private lists, feeds and export requests. It leaves settled billing history and transferred assets with their respective owners. |
| cascade | Dependent rows are removed when their parent is removed. Check shared access and pending webhook deliveries before closure. |
| case | Separate billing, copyright, moderation, abuse and dispute evidence. Restrict access, record the reason and expiry for each retained field, and remove unnecessary identifiers separately. Never assume indefinite retention. |
| review | Check broadcaster and platform IDs, media, staff attribution, free text, logs, bot output and consent records individually. Preserve the minimum exclusion needed to prevent republication. |
| keep | Preserve shared catalog, operational state and non-identifying aggregates. Rebuild derived outputs and review indirect links to removed items. |

## External completion checklist

- Revoke Twitch authorization, stop chat listeners and invalidate live sessions and pending jobs. Check Redis, browser sessions, push devices, delivery queues and webhook retries.
- Remove or update OpenSearch documents and cached profile and link previews. Recheck SQL views and refresh materialized rankings, hourly metrics and clip results as appropriate.
- Review owned objects, rendered videos, transcripts, downloads, exports, clip packs, CDN copies and published countdown destinations. Apply the approved media and attribution decision.
- Check the support inbox, email provider, Stripe, external webhooks, telemetry, analytics, request logs and crash reporting. Search by verified identifiers under controlled access. Review any third-party data separately.
- Keep a minimal private receipt with case reference, execution time, reviewed exceptions, deletion checks, residual tasks and expiration dates. Reapply confirmed removals before restoring recovered data to service. Do not put identifiers or exports in public logs.
