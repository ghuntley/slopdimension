# 0011: Expose durable viewer playback state

- Status: Accepted
- Date: 2026-08-30

## Context

Channel viewers need to see the message currently being published and the new submissions waiting to air. Every reader in a channel should receive the same metadata, late joiners must be able to hydrate it, and presentation changes must not replace the browser's continuous HLS session. Internal media records also contain operational details that are not suitable for public clients.

## Decision

Persist the actor's current message, playback kind, start time, and expected duration on the channel stream. The per-channel actor is the only writer of this playback state. It records a live or historical item after the long-lived publisher accepts its feeder, clears or replaces the state at every terminal transition, and clears stale state when a replacement actor starts.

Expose viewer state through a sanitized media-context snapshot. It contains public message fields for the current item and at most the first 100 visible, committed, not-yet-delivered submissions in stable chronological order, plus the complete queue count and coarse encoding status. Historical replay is identified while it is playing but is not reserved or exposed as a future schedule.

Hydrate each channel LiveView from PostgreSQL and broadcast replacement snapshots on a PubSub topic keyed by channel ID after enqueue, encoding, playback, and moderation transitions. PubSub is an invalidation and delivery mechanism; PostgreSQL remains the recovery source. The snapshot never exposes visitor identifiers, IP hashes, archive paths, errors, credentials, or publisher handles.

The HLS iframe remains mounted at one stable channel URL. Viewer metadata describes the actor's current source feeder; normal HLS buffering means an individual browser can display it several seconds later. Viewers cannot select clips or mutate scheduling state.

## Consequences

- Readers share one channel broadcast and receive consistent, reconnect-safe metadata.
- Current playback adds small durable writes at feeder boundaries and snapshot broadcasts at public state transitions.
- Queue visibility does not change durable ordering, live priority, replay selection, or at-least-once recovery.
- The UI must treat snapshots as replacements and must not remount the player while applying them.

## Rejected Alternatives

- Query channel actor memory from each viewer: late joins and actor restarts would not have a durable recovery source.
- Maintain a queue in each browser: readers could disagree and moderation changes could leave stale content visible.
- Reserve future historical replays: changes the persisted shuffle algorithm merely to support presentation.
- Change the iframe URL at clip boundaries: turns the broadcast back into a client-side playlist and disconnects readers.
