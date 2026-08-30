# 0004: Use PostgreSQL as the durable system of record

- Status: Accepted
- Date: 2026-08-29

## Context

Channels and messages must survive restarts, administrators need reliable moderation history, and reconnecting clients need a consistent source from which to rebuild room state.

## Decision

Use PostgreSQL through Ecto as the durable system of record for channels, messages, admins, bans, and audit events. Retain messages indefinitely in the MVP while exposing only the newest 100 messages on initial room load. Search and older-message pagination are deferred.

Channel slugs are unique. Recent-message queries use an index covering channel and insertion order with a stable ID tie-breaker. Foreign keys preserve target relationships where deletion is not allowed; audit targets also retain safe descriptive metadata so historical events remain intelligible.

Administrative message deletion is a soft deletion: public chat shows a moderator tombstone while the original body is restricted to authorized audit review. Audit events are append-only through application APIs. Each successful administrative mutation and its audit event commit in the same database transaction; failed mutations create no audit event.

## Consequences

- Realtime delivery can recover from durable state after reconnects or restarts.
- Indefinite retention creates ongoing storage and privacy obligations that must be revisited before production policy changes.
- Soft-deleted content remains sensitive and requires strict authorization.
- Queries and migrations must preserve deterministic ordering and transactional audit guarantees.

## Rejected Alternatives

- Ephemeral or process-only history: cannot satisfy restart recovery or audit needs.
- Separate datastores for chat and moderation: complicates transactions without a current scaling requirement.
- Hard-delete moderated bodies: prevents authorized review of moderation decisions.
