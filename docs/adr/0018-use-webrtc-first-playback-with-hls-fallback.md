# 0018. Use WebRTC-first playback with HLS fallback

- Status: Accepted
- Date: 2026-08-30
- Extends: ADR 0007 and ADR 0010

## Context

Low-latency HLS is compatible and resilient, but fresh readers can take several seconds to establish a session and buffer fragmented MP4 parts. WebRTC starts faster, but ICE can fail behind restrictive NATs, firewalls, or proxies. WHEP signaling and the ICE media path are separate connectivity boundaries.

## Decision

Keep the continuous RTSP publisher as the single channel source in MediaMTX. Enable WebRTC/WHEP and continuously warmed low-latency HLS for every public channel.

Proxy WebRTC page assets and WHEP methods through a same-origin Phoenix public-media controller. Validate channel and path components, restrict forwarded headers, rewrite WHEP `Location` responses to the public path, and expose no publisher credentials.

Mount WebRTC and HLS readers concurrently. Prefer WebRTC once it receives a live stream; if it does not become playable promptly, reveal the already-loading HLS reader. Keep controls attached to the active reader. Support `media_transport=hls` for deterministic fallback diagnostics.

Use static UDP and TCP ICE listeners with STUN discovery. Deployments that block direct ICE connectivity require TURN; HLS remains functional without TURN.

## Consequences

- WebRTC provides faster startup and lower latency when ICE succeeds.
- Warm HLS remains the compatibility and failure fallback.
- Both readers briefly consume resources while connectivity is decided.
- Signaling success alone does not prove WebRTC media connectivity.
- Browser acceptance must independently prove live WebRTC and playable forced HLS.
