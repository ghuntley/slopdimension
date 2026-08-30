# 0013: Separate durable media votes from ephemeral audience reactions

- Status: Accepted
- Date: 2026-08-30

## Context

People watching the same channel should see one another's heart and dislike activity as a live, high-volume visual experience. A viewer may tap repeatedly or hold a reaction control, but durable totals must represent one vote per anonymous identity and video. Reactions must follow a clip when it returns as historical playback without changing the channel's continuous stream.

## Decision

Attach reactions to the durable message-media row selected by the channel actor. Store at most one `like` or `dislike` per anonymous visitor and media item under a database unique constraint. A visitor may replace that vote; repeated matching reactions do not create additional rows. Clearing browser state creates a new anonymous identity under the limitations accepted in ADR 0003.

Expose the current media ID and aggregate unique totals in the sanitized playback snapshot. Resolve a viewer's own vote separately. Never expose visitor IDs, IP-derived values, or nicknames in public reaction snapshots or browser events.

Treat rapid taps and held-button pulses as bounded ephemeral events. Validate that their media item is still the visible item playing in that channel, enforce a per-visitor pulse rate, and publish anonymous bursts only on the channel-isolated playback topic. Publish durable aggregate changes only after the vote transaction commits. Late joiners and reconnecting viewers hydrate totals from PostgreSQL; PubSub supplies live deltas and animation hints, not recovery state.

Reaction state and events never influence channel actors, live-delivery cursors, replay generations, clip selection, the muxer, or the stable HLS URL. Both the home television and channel room may render the same interaction, including inside a fullscreen video stage, while keeping the existing player iframe mounted.

## Consequences

- Unique totals remain meaningful while repeated participation can still feel abundant and immediate.
- Historical replay shows the same totals because votes belong to media, not a playback occurrence.
- Animation bursts may be dropped under load without losing durable vote state.
- Anonymous-session continuity discourages casual duplicate voting but is not strong identity proof.

## Rejected Alternatives

- Persist every tap: makes totals easy to inflate and turns a visual effect into unbounded write load.
- Attach votes to a playback occurrence: loses history when the same media is replayed.
- Let reactions affect scheduling: couples audience activity to the continuous-stream correctness boundary.
- Broadcast visitor identity with bursts: adds privacy exposure without improving the interaction.
