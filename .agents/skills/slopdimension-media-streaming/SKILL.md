---
name: slopdimension-media-streaming
description: Implement or review SlopDimension message-video encoding, channel actors, MediaMTX RTSP/HLS feeds, media archives, delivery recovery, or media operations.
---

# SlopDimension Media Streaming

Read ADR 0007, ADR 0008, ADR 0009, and ADR 0010 completely before changing media behavior. Also use the realtime-chat skill when message publication or room events change, and the moderation-security skill when archive access or deletion behavior changes.

## Preserve durable ordering

- Commit a message, pending media row, and unique Oban job in one transaction.
- Encode outside LiveView and never delay realtime chat on FFmpeg, MediaMTX, or filesystem availability.
- Keep one registered actor per active channel. Query PostgreSQL after every wake-up; PubSub is only a hint.
- Keep one long-lived RTSP muxer per active channel. Switch finite stream-copy feeders without closing the muxer or changing the browser HLS URL.
- Advance the durable cursor only after the finite feeder exits successfully and all of its output has been accepted by the muxer input. Never derive queue acknowledgement from accumulated durations or muxer timestamps; rounding drift can permanently stall a long-running feed.
- Bound each feeder by its expected duration plus a small operational grace period. Treat a timeout as a clip failure without closing the channel muxer.
- Expect at-least-once playback after crashes. Do not claim exact-once delivery.
- Keep historical replay state separate from the live-delivery cursor. Drain live clips first, then select only ready, visible, already-delivered media from the same channel.
- Persist full-catalog shuffle generations and random ranks. Do not repeat eligible history before a cycle completes, and put newly delivered live clips into the following replay cycle.

## Keep media safe and operable

- Invoke FFmpeg with an executable and argument vector, never a shell command containing user text.
- Place user text in controlled files, disable FFmpeg text expansion, bound duration, and sanitize stored errors.
- Resolve archive paths beneath the configured root. Store relative paths only, reject traversal, write temporary files on the same mount, and atomically rename completed output.
- Serve archive files only through authenticated admin routes with byte-range support. Never add the archive root to Phoenix static paths.
- Hide moderated media transactionally, interrupt it if currently publishing, and retain it only for authorized audit review.
- Keep publisher credentials and MediaMTX control/metrics endpoints private. Public readers receive no publishing authority.

## Verify deterministic boundaries

Use StreamData for duration bounds, safe path construction, wrapping determinism, ordered cursor reduction, replay-generation invariants, and pure media state transitions. Use examples for Oban transactions, randomized full-cycle coverage, live-over-replay priority, filesystem publication, admin authorization, process recovery, RTSP publication, HLS playback, and moderation interruption. Tag tests that require FFmpeg or MediaMTX.
