# 0023: Layer channel creative direction over video storyboards

- Status: Accepted
- Date: 2026-08-30
- Extends: ADR 0020, ADR 0021, and ADR 0022

## Context

The global storyboard prompt gives every video the same visual identity. Channels need distinct,
administrator-controlled creative direction without allowing configuration to weaken moderation,
factuality, the three-beat storyboard schema, or the eight-second archive contract.

## Decision

Persist a bounded creative-direction string and monotonically increasing prompt revision on each
channel. Seed curated directions for system feed channels and a deterministic name-, slug-, and
topic-derived direction for every other channel. Only enabled administrators may edit this value
through the existing authenticated and audited channel workflow.

Keep the global storyboard system prompt authoritative. Pass channel creative direction separately
through the bounded Jido storyboard workflow as style guidance subordinate to all global rules.
Persist the applied channel prompt revision with each message-media storyboard.

When direction changes, enqueue a channel-scoped, revision-keyed backfill. Regenerate undeleted,
non-hidden media through the existing bounded media queue and retain the current playable archive
until its replacement succeeds. Ignore work for superseded prompt revisions. Manual regeneration
always uses the latest channel revision.

Do not expose creative direction publicly, include it in logs, or copy it into audit metadata.

## Consequences

- Channels gain durable, independently editable visual identities.
- Existing visible clips converge gradually without a synchronous or unbounded Reactor burst.
- Stored prompt revisions make outdated media observable and retries reproducible.
- Hidden and deleted media remain excluded from regeneration.

## Rejected Alternatives

- Replace the global system prompt per channel: permits incompatible duration, schema, or safety rules.
- Regenerate every clip synchronously on edit: makes an admin request expensive and failure-prone.
- Apply prompt changes only to new messages: leaves historical replay visually inconsistent forever.
