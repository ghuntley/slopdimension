# 0017. Ingest family-safe RSS stories as channel video

Status: Accepted

## Context

SlopDimension needs an always-present, read-only ABC News channel whose stories enter the same durable message, encoding, playback, replay, reaction, and moderation systems as visitor messages. Feed and article content are untrusted. Duplicate GUIDs must never produce duplicate broadcasts.

## Decision

Maintain a system-bound `abc-news` channel and durable feed source. Poll the canonical ABC News RSS URL immediately at startup and every five minutes on a single-concurrency Oban queue. Import the initial feed oldest-first and use a database unique constraint over source and hashed GUID for concurrency-safe deduplication.

Fetch with Req and restrict redirects and article URLs to ABC News. Extract bounded visible text with Floki and submit it to the existing family-safe Jido classifier before creating a message. Rejected items create no message or media. Accepted items create a system-authored ordinary message, a moderation decision with source `feed`, and ordinary message media in one transaction. The encoder produces a silent 1280x720 H.264 slideshow lasting 30–60 seconds. Image caption/alt text, but not pixels, is classified under the selected text-only image policy.

The public channel is feed-only. Archiving pauses polling without silently restoring it. Operational health appears on the existing authenticated media administration route.

## Consequences

Feed videos use the existing delivery and moderation mechanics. Full article HTML is never persisted. Administrators can rename the channel without breaking its system binding. Publishers remain responsible for redistribution rights.
