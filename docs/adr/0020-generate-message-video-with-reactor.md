# 0020: Generate message video with Reactor

- Status: Accepted
- Date: 2026-08-30
- Supersedes: The FFmpeg-authored message-video decisions in ADR 0008 and ADR 0017, and the FFmpeg generation reference in ADR 0019
- Extends: ADR 0010 and ADR 0014

## Context

Chat and feed messages currently become deterministic text cards or slideshows authored by FFmpeg.
The product instead needs each already-admitted message to become a short AI-generated visual story.
The continuous MediaMTX publication, durable ordering, private archive, and moderation boundaries must
remain intact. Reactor is a live session API rather than a prompt-in/file-out endpoint, and its
server SDK downloads recordings as MPEG-TS.

## Decision

After ordinary family-safe admission, use a separate bounded Jido pool to create a strict visual
storyboard through the existing administrator-managed Codex connection. Do not send visitor or
network identifiers. Persist the validated storyboard, writer model, version, and deterministic seed
on message media so retries reuse the same instructions. Classify the resulting prompts again before
they can leave the application; ambiguity or unsafe output fails closed.

Render the storyboard with the hosted `reactor/longlive-v2` model through its server-side Python SDK.
Chat clips use five chunks, approximately six seconds, and feed clips use fifteen chunks,
approximately eighteen seconds. Pause at the target, request the full recording, download it to the
shared archive mount, and terminate the Reactor session in all outcomes. Keep the Reactor API key only
in encoder-node runtime environment and exclude credentials, prompts, provider payloads, and session
handles from logs and operational state.

Normalize the downloaded Reactor recording to the existing silent 1280x720, 30 fps, H.264 baseline
MP4 contract with FFmpeg before probing, checksumming, and atomic publication. FFmpeg remains the
transport normalizer, system-card generator, finite feeder, and continuous RTSP muxer; it no longer
authors message visuals.

Bump the encoding version and backfill all visible media gradually at one concurrent Reactor session
by default. An upgrade leaves its previous ready archive active until the replacement publishes
successfully. New terminal failures use the neutral failure card; failed upgrades retain their older
playable archive and sanitized operational error.

Expose only an `ai_visualization` render-kind marker to viewers so both television surfaces can label
generated imagery. Keep storyboards, archive paths, provider details, and errors private. The existing
authenticated media administration route may show configuration presence, version counts, and
sanitized errors.

## Consequences

- Visual output is no longer byte-deterministic, though retries reuse a stable storyboard and seed.
- Encoder nodes require Python, the pinned Reactor SDK, Reactor credentials, FFmpeg, FFprobe, and the
  existing shared archive mount.
- Reactor session time is billable, so concurrency is conservative and every exit path disconnects.
- Feed imagery is illustrative and is labeled as AI-generated rather than presented as source footage.
- Message publication remains independent of rendering latency and provider availability.

## Rejected Alternatives

- Send message text directly to Reactor: produces weaker, less controllable results and skips the
  strict storyboard boundary.
- Generate in the browser: couples durable encoding to a connected visitor and exposes session
  authority.
- Replace MediaMTX and the continuous publisher: unnecessarily expands the change into the stable
  broadcast and recovery architecture.
- Keep 1280x704 recordings without normalization: breaks the shared clip contract during gradual
  backfill and risks downstream reader resets.
