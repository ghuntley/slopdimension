---
name: slopdimension-media-streaming
description: Implement or review SlopDimension message-video encoding, channel actors, MediaMTX RTSP/WebRTC/HLS feeds, media archives, delivery recovery, or media operations.
---

# SlopDimension Media Streaming

Read ADR 0007, ADR 0008, ADR 0009, ADR 0010, ADR 0011, ADR 0012, ADR 0013, and ADR 0018 completely before changing media behavior. Read ADR 0014 when work can create message media or encoding jobs and ADR 0015 when account login can merge reaction identities. Also use the realtime-chat skill when message publication or room events change, and the moderation-security skill when archive access, deletion behavior, anonymous reactions, or classified content changes.

## Preserve durable ordering

- Commit a message, pending media row, and unique Oban job in one transaction.
- Create that transaction only after the moderated admission boundary returns a confidently safe decision. Rejected and encrypted pending submissions have no message-media row, encode job, playback notification, or place in a channel actor's durable queue.
- Encode outside LiveView and never delay realtime chat on FFmpeg, MediaMTX, or filesystem availability.
- Keep one registered actor per active channel. Query PostgreSQL after every wake-up; PubSub is only a hint.
- Keep one long-lived RTSP muxer per active channel. Switch finite stream-copy feeders without closing the muxer or changing the browser HLS URL.
- Advance the durable cursor only after the finite feeder exits successfully and all of its output has been accepted by the muxer input. Never derive queue acknowledgement from accumulated durations or muxer timestamps; rounding drift can permanently stall a long-running feed.
- Bound each feeder by its expected duration plus a small operational grace period. Treat a timeout as a clip failure without closing the channel muxer.
- Expect at-least-once playback after crashes. Do not claim exact-once delivery.
- Keep historical replay state separate from the live-delivery cursor. Drain live clips first, then select only ready, visible, already-delivered media from the same channel.
- Persist full-catalog shuffle generations and random ranks. Do not repeat eligible history before a cycle completes, and put newly delivered live clips into the following replay cycle.

## Expose viewer state without controlling playback

- Let the channel actor remain the sole writer of current playback transitions. Hydrate public state from PostgreSQL and use channel-isolated PubSub snapshots for connected readers.
- Public snapshots contain only display-safe message fields, playback kind and timing, a bounded new-submission queue, and coarse encoding status. Never expose visitor identifiers, archive paths, internal errors, credentials, or process handles.
- Treat viewer snapshots as replacement state. New-submission queues follow the durable delivery cursor; do not reserve randomized historical choices for presentation.
- Keep browser readers mounted at stable WebRTC and HLS URLs across clips and LiveView updates. Prefer a live WebRTC reader, load warmed low-latency HLS concurrently, and reveal HLS when ICE or WebRTC startup fails. UI controls act on the active local reader but never choose clips or reconnect the channel source.
- Treat WHEP signaling and ICE media reachability as separate boundaries. A same-origin HTTP proxy can carry WHEP requests but cannot substitute for reachable UDP/TCP ICE candidates or TURN. Preserve HLS fallback whenever WebRTC is enabled.
- Validate proxied WebRTC paths against a public channel and a strict path-component allowlist. Forward only required WHEP headers, rewrite session `Location` headers to the public origin, and never forward publisher credentials.
- Describe now-playing metadata as the actor's source item rather than frame-exact browser playback because WebRTC and HLS readers have different client latency.
- Distinguish clip transitions from home television tuning. A deliberate channel tune may hand one browser reader to another stable HLS URL, but it must not mutate either channel's actor, muxer, queue, or replay schedule. Include channel identity in metadata events so stale updates can be rejected after tuning.
- Identify the current message-media item in sanitized viewer state and include its aggregate unique reaction totals. Resolve a viewer's own vote separately; never expose the anonymous visitor identifier used by the persistence constraint.
- Keep reactions attached to media across live delivery and historical replay. Reaction mutations must validate the visible current media but must never influence actors, muxers, cursors, replay generations, or clip selection.
- During an account identity merge, retain at most one durable reaction per canonical user and media item. The most recently updated source or canonical vote wins with a deterministic ID tie-breaker; publish corrected aggregate state for affected current media without remounting or reconnecting the stream.

## Keep media safe and operable

- Invoke FFmpeg with an executable and argument vector, never a shell command containing user text.
- Place user text in controlled files, disable FFmpeg text expansion, bound duration, and sanitize stored errors.
- Resolve archive paths beneath the configured root. Store relative paths only, reject traversal, write temporary files on the same mount, and atomically rename completed output.
- Serve archive files only through authenticated admin routes with byte-range support. Never add the archive root to Phoenix static paths.
- Hide moderated media transactionally, interrupt it if currently publishing, and retain it only for authorized audit review.
- Keep publisher credentials and MediaMTX control/metrics endpoints private. Public readers receive no publishing authority.

## Verify deterministic boundaries

Use StreamData for duration bounds, safe path construction, wrapping determinism, ordered cursor reduction, replay-generation invariants, and pure media state transitions. Use examples for Oban transactions, randomized full-cycle coverage, live-over-replay priority, filesystem publication, admin authorization, process recovery, RTSP publication, WebRTC-first selection, HLS fallback, and moderation interruption. Browser validation must prove that WebRTC has a live `MediaStream` and that forced HLS reaches a playable state. Tag tests that require FFmpeg or MediaMTX.
