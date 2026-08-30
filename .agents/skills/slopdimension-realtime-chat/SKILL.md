---
name: slopdimension-realtime-chat
description: Implement or debug SlopDimension realtime rooms, Phoenix PubSub, Presence, message streams, reconnect behavior, participant counts, or multi-client chat tests. Do not use for unrelated Phoenix UI work without a realtime room concern.
---

# SlopDimension Realtime Chat

Read [ADR 0002](../../../docs/adr/0002-use-pubsub-and-presence-for-realtime-chat.md), [ADR 0004](../../../docs/adr/0004-use-postgresql-as-the-durable-system-of-record.md), and [ADR 0006](../../../docs/adr/0006-use-property-based-testing-for-domain-invariants.md) before changing room behavior. Read [ADR 0011](../../../docs/adr/0011-expose-durable-viewer-playback-state.md) when a room displays viewer playback state, [ADR 0013](../../../docs/adr/0013-separate-durable-media-votes-from-ephemeral-audience-reactions.md) when viewers react to current media, [ADR 0014](../../../docs/adr/0014-gate-chat-admission-with-supervised-jido-classification.md) when work can create or admit chat content, and [ADR 0015](../../../docs/adr/0015-use-passwordless-accounts-to-claim-anonymous-identities.md) when authentication changes visitor identity.

Use the `slopdimension-media-streaming` skill when a committed room event also enters an RTSP/HLS feed.

## Maintain committed, isolated room state

- Key PubSub and Presence topics by stable channel ID through shared topic helpers. Never derive authorization from a client-supplied topic string.
- Resolve and authorize the channel before subscribing. Subscribe only after the LiveView is connected.
- Validate and commit each message through `SlopDimension.Chat` before broadcasting its persisted representation.
- Resolve merged visitor IDs to the canonical account identity before admission, targeted subscriptions, rate checks, and new durable mutations.
- Admit every new message through the supervised classifier before ordinary message persistence. A rejected or privately queued submission must never enter message streams, room PubSub, recent history, playback snapshots, or Presence metadata.
- Treat later approval of an encrypted pending submission as a normal committed message event. Broadcast it exactly once after its message/media transaction succeeds, and send queue or rejection status only on the originating visitor topic.
- Use database message IDs as stream identities. Make hydration plus later broadcasts idempotent so reconnects cannot duplicate messages.
- Renewed authentication sessions may disconnect old LiveSockets. Rehydrate the canonical identity idempotently after reconnect without duplicating messages, Presence entries, queue status, or reactions.
- Query the newest 100 visible messages using a stable timestamp-and-ID order, then present them chronologically.
- Treat Presence as ephemeral connection state, not durable membership. Expect brief join/leave churn during reconnects.
- Broadcast explicit events for created messages, moderation tombstones, channel status changes, and targeted ban enforcement. A room event must never affect another room.
- Hydrate playback snapshots from durable state, consume them as idempotent replacements, and keep their PubSub topics keyed by the same stable channel boundary. Late joins and reconnects must converge without duplicating queue entries.
- Publish reaction-state changes only after persistence. Apply commutative aggregate deltas to connected readers, while PostgreSQL-backed snapshots remain the recovery source.
- Keep rapid reaction bursts anonymous, bounded, ephemeral, and channel-isolated. Include media identity so LiveViews can discard a burst after a clip transition or television tune; never push internal voter identity to browsers.

## Keep the UI resilient

- Render empty, validation-error, disconnected, archived, and banned states explicitly.
- Preserve typed input across recoverable errors and focus the composer after successful sends.
- Auto-scroll only when the reader is already near the newest message; do not pull a reader away from older content.
- Prevent posting to archived channels and notify connected visitors when a channel is archived.

## Verify realtime behavior

Use example-based multi-client LiveView tests for actual PubSub delivery, Presence joins/leaves, reconnection, tombstones, archive events, playback snapshot replacement, reaction bursts and vote deltas, late-join hydration, and cross-room isolation. Keep asynchronous assertions bounded and assert observable outcomes rather than process timing.

Use StreamData properties at deterministic boundaries: slug normalization; newest-100 filtering, bounds, and ordering; topic construction; and duplicate-resistant reduction of generated event sequences. Do not property-test scheduler timing or live network behavior. Run formatting, warning-free compilation, relevant properties, and multi-client tests.
