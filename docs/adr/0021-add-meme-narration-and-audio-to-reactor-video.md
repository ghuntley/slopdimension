# 0021: Add meme narration and audio to Reactor video

- Status: Accepted
- Date: 2026-08-30
- Supersedes: The silent media contract in ADR 0008 and ADR 0020
- Extends: ADR 0010 and ADR 0020

## Context

Reactor-generated visuals alone produce a dry, silent television feed. Chat and feed messages need
an authored audiovisual point of view: a concise spoken script, visibly timed reaction beats, and
playful pacing. Audio must remain compatible across archived clips, idle cards, the long-lived RTSP
publisher, WebRTC, and HLS.

## Decision

Have the bounded Jido storyboard workflow return a versioned structured object containing visual
prompts, one short caption per scheduled scene, and a concise family-safe narration. Direct the
writer toward energetic, internet-native humor and visual metaphor without inventing news facts,
mocking victims, or weakening moderation. Validate word counts and caption lengths, and classify all
visual prompts, captions, and narration before sending prompts to Reactor or synthesizing speech.

Keep Reactor responsible for the generated imagery. After downloading its recording, synthesize the
validated narration locally with `espeak-ng`, overlay the validated timed captions from controlled
files, and use FFmpeg only to compose and normalize those assets into the archive contract. Version 4
clips contain H.264 baseline video and stereo 48 kHz AAC audio. Caption text and narration are passed
through files and argument vectors, never shell commands.

Give idle and failure cards silent AAC tracks so the long-lived publisher always starts with stable
video and audio streams. Preserve both streams through finite MPEG-TS feeders and the continuous RTSP
muxer. Backfill older silent media through the existing versioned upgrade path.

## Consequences

- Every newly encoded message clip has spoken narration, timed meme-style captions, and Reactor
  visuals.
- Speech quality is deterministic and locally available without another hosted credential; the
  speech implementation can be replaced behind configuration later.
- The continuous broadcast now carries both H.264 and AAC, including while idle.
- Existing version 3 archives remain available until their version 4 replacement publishes
  atomically.

## Rejected Alternatives

- Keep silent Reactor footage: does not provide the requested authored, meme-like segment.
- Ask Reactor visuals to render words: generated text is unreliable and bypasses controlled caption
  rendering.
- Add a second hosted speech provider: adds credentials, availability, and billing without being
  necessary for the initial narrated contract.
