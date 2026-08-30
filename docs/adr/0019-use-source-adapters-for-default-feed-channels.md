# 0019. Use source adapters for default feed channels

- Status: Accepted
- Date: 2026-08-30
- Extends: ADR 0017

## Context

The ABC News feed is no longer the only system-managed channel. SlopDimension also needs an always-present, feed-only “Am I the Asshole” channel sourced from Reddit's Atom feed. Feed formats, host policies, content extraction, attribution, and video branding differ, while moderation, deduplication, message publication, encoding, and playback must remain shared.

Anonymous Reddit article and JSON requests are blocked from the deployment network. The Atom feed already contains the complete post body, and public usernames are unnecessary for the channel experience.

## Decision

Represent default feeds as source configurations with a stable key, channel metadata, feed URL and format, allowed hosts, publisher identity, and rendering brand. Bootstrap and scheduled workers enumerate every configured source while durable GUID hashes remain scoped to a feed source.

Keep ABC extraction on its allowlisted article pages. Parse Reddit as Atom and use its embedded HTML body without a second page request. Accept only ordinary AITA or WIBTA dilemma entries, excluding moderator, forum, announcement, and meta entries. Use author data transiently for filtering only; do not persist or render Reddit usernames.

Normalize and bound all extracted text, then apply the existing family-safe classifier before creating a message, media row, or encoding job. Accepted entries use deterministic `system:<source-key>` identities and source-specific branding while entering the ordinary continuous channel pipeline. Archiving a system channel pauses its ingestion without bootstrap reactivation.

Expose sanitized health for each configured source on the existing authenticated media administration route. Keep polling serialized and honor conditional requests and upstream rate-limit failures.

## Consequences

- Adding a feed source does not require copying the ingestion pipeline or changing the database schema.
- Reddit ingestion avoids blocked page requests and does not retain public author identity.
- Every source shares the same moderation-before-publication, deduplication, FFmpeg, and playback guarantees.
- Format and host policies remain explicit instead of accepting arbitrary feed URLs.
