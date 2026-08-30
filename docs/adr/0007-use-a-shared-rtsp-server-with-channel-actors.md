# 0007: Use a shared RTSP server with per-channel actors

- Status: Accepted
- Date: 2026-08-30

## Context

Every active chat channel needs a continuous video feed. A server and software encoder per channel would waste resources for idle rooms and make browser delivery, authentication, and observability difficult to operate.

## Decision

Run one MediaMTX instance that exposes RTSP and low-latency HLS. Give each channel the stable path `channels/:slug` and one Elixir actor under a registry and dynamic supervisor. The actor serializes ready message clips and publishes them with FFmpeg stream-copy. When no message is ready, the actor publishes a compatible idle clip on a loop without re-encoding it.

Start actors for all non-archived channels, stop them on archive, and restore them on channel restoration. Persist a delivery cursor in PostgreSQL. Actors reconcile durable state after restart and treat PubSub only as a low-latency notification. Cursor advancement is at-least-once: a crash may replay the current clip but cannot silently skip it.

RTSP publishing is credential-protected and restricted to internal hosts. Reading is public. Browser playback uses HLS through the Phoenix HTTPS origin. On exe.dev, raw RTSP is a local or direct-network endpoint because the documented public proxy is HTTP(S).

## Consequences

- More than one hundred idle channel actors are lightweight because encoding is not continuous.
- MediaMTX owns protocol fan-out while OTP owns channel ordering and recovery.
- The shared media service and archive mount are production dependencies.
- Exact-once visual playback is not promised across process crashes.

## Rejected Alternatives

- One RTSP listener and encoder per channel: excessive idle CPU and operational surface.
- Browser-native RTSP: browsers do not provide portable native RTSP playback.
- Process-only queues: lose ordering and recovery on restart.
