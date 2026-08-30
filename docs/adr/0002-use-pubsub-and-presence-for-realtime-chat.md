# 0002: Use PubSub and Presence for realtime chat

- Status: Accepted
- Date: 2026-08-29

## Context

Every connected visitor in a channel must observe the same committed messages and current participants without receiving events from other channels. Connections can drop and reconnect, and Presence information is inherently transient.

## Decision

Use Phoenix PubSub topics keyed by stable channel ID and Phoenix Presence on the same room boundary. A message is validated and committed to PostgreSQL before its persisted representation is broadcast. LiveViews subscribe only after their channel has been resolved and authorized.

On join, load the newest 100 visible messages from PostgreSQL and render them in chronological order. Treat database IDs as event identities so broadcasts and reconnect hydration cannot duplicate a rendered message. Presence is ephemeral and is never the system of record for membership.

Moderation tombstones, channel archive/restore status, and ban enforcement events use explicit event shapes on the affected room or visitor topics. Topic helpers live outside templates so publishers and subscribers construct identical topic names. The design remains compatible with a clustered PubSub adapter, although the first deployment may run one application node.

## Consequences

- Broadcasts describe committed state, so reconnecting clients can recover from PostgreSQL.
- Topic isolation is a security and correctness invariant that requires multi-client tests.
- Presence counts may briefly change during reconnects and must not be treated as durable membership.
- A future clustered deployment must configure distributed PubSub and Presence consistently across nodes.

## Rejected Alternatives

- Broadcast before persistence: clients could display messages that never committed.
- Store chat only in process memory: history and restart recovery would be lost.
- Poll PostgreSQL for room updates: increases latency and database load while losing native presence behavior.
