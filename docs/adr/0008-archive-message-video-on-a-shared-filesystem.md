# 0008: Archive message video on a shared filesystem

- Status: Accepted
- Date: 2026-08-30

## Context

Every committed message must eventually have a permanent video clip. Encoding and storage can fail independently of chat delivery, multiple workers may run concurrently, and moderated content must disappear publicly without destroying authorized audit evidence.

## Decision

Insert the message, media record, and unique Oban job in one PostgreSQL transaction. Encode a deterministic silent H.264 MP4 asynchronously with FFmpeg. Store it beneath a configured shared POSIX archive root using a relative, channel-isolated path. Write temporary output in the destination directory and atomically rename it after successful encoding. PostgreSQL stores state, metadata, checksums, errors, and relative paths; it never stores video bytes or machine-specific absolute paths.

All media-capable nodes mount the archive at the same absolute location. Oban and unique database constraints own job coordination; filesystem locks do not. Backfill every visible historical message idempotently, while seeding live playback with only the newest 100 historical messages per channel.

Archived clips are admin-only and support HTTP range requests. Deleting a message marks its media hidden and interrupts or suppresses public feed delivery, while retaining the file for authorized review. Automatic failures retry; a terminal failure produces a neutral feed card and remains retryable by an admin.

## Consequences

- Horizontal encoder workers require a durable shared filesystem with atomic rename semantics.
- Operators must monitor capacity, permissions, backups, and mount health.
- Files remain private behind application authorization.
- A later move to object storage requires a superseding decision or storage adapter.

## Rejected Alternatives

- S3-compatible object storage: not selected for this deployment.
- PostgreSQL blobs: would inflate database backups and I/O.
- Encoding in the LiveView request path: would delay chat and couple posting to media availability.
