# 0009: Use persisted, channel-isolated random historical replay

- Status: Accepted
- Date: 2026-08-30
- Supersedes: The idle-loop decision in ADR 0007 and newest-100 playback seeding in ADR 0008

## Context

A continuous channel feed must remain useful when no new messages are ready. Repeating an idle card or a small recent window makes the feed stale, while unconstrained random sampling can replay the same clips too frequently. Moderated content and content from other channels must never enter a public feed.

## Decision

When the durable live queue is empty, select from every successfully encoded, visible, already-delivered clip belonging to that channel. Use a persisted shuffle cycle: each media row has a replay generation and random rank, and each channel stream has a current replay cycle. A completed historical clip moves to the next generation with a fresh rank. Advance the channel cycle only after all eligible clips in the current cycle have played, preventing repeats before full catalog coverage.

Finish the currently playing historical clip before switching to ready live messages. Drain live messages chronologically, then resume the persisted historical cycle. A newly delivered live clip joins the following replay cycle. Avoid repeating the same clip across a cycle boundary when alternatives exist; a single eligible clip may repeat. Use the idle card only when no live or historical clip is playable.

Persist replay progress in PostgreSQL independently from the durable live-delivery cursor. A crash may replay the clip that was in progress, preserving the existing at-least-once guarantee. Hide and interrupt moderated media immediately. Selection always includes a stable channel predicate and never uses a global media pool.

## Consequences

- Long-idle feeds rotate through their complete channel history without favoring only recent messages.
- Replay generates continuous stream-copy work for channels with history even when they have no viewers.
- Each completed replay performs a small durable state update.
- Random ranks change each cycle while generation numbers make the anti-repetition guarantee deterministic.

## Rejected Alternatives

- Loop the idle card: provides no channel content during quiet periods.
- Replay only the newest 100 clips: creates a visibly repetitive recent-content loop.
- Independent random sampling: permits immediate and frequent repeats.
- A global historical pool: violates channel isolation.
