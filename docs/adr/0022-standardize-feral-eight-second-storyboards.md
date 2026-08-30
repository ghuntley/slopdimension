# 0022: Standardize feral eight-second storyboards

- Status: Accepted
- Date: 2026-08-30
- Supersedes: The restrained creative direction and variable durations in ADR 0020 and ADR 0021
- Extends: ADR 0014 and ADR 0021

## Context

The first narrated Reactor storyboards remain too close to polished editorial illustration. Chat and
feed clips also use different durations, making the channel rhythm inconsistent. The product needs a
recognizable, fast, intentionally excessive visual language rather than generic cinematic scenes.

## Decision

Give every chat and feed clip the same three-beat Italian-brainrot structure. Storyboard prompts use
random combinations of recognizable brainrot characters, fruits, animals, objects, surreal 3D
transformations, saturated color, and aggressive camera motion. The action must remain connected to
the admitted source content. Narration and captions use the same hyper-online cadence while remaining
inside the existing family-safe moderation and factuality boundaries.

Schedule beats at Reactor chunks 0, 2, and 4 and render seven chunks. Keep the Reactor session live
through recording download, then normalize the archive to exactly 8.000 seconds. Use the same timing
for chat and feed clips. Persist storyboard version 3 and encoding version 5 so existing visible
media is gradually regenerated while its previous archive remains playable until atomic replacement.

## Consequences

- Every channel gets one consistent eight-second rhythm.
- Feed scripts must compress the source to 12–22 words; chat scripts remain 5–18 words.
- Recognizable meme references may age and require later prompt refreshes.
- Reactor still creates the visuals; FFmpeg remains limited to caption/audio composition and transport
  normalization.

## Rejected Alternatives

- Keep restrained editorial prompts for feed content: preserves the visual style the product rejects.
- Use a recurring original mascot cast: reduces the requested novelty and recognizable meme canon.
- Render fewer than seven chunks: may not provide eight seconds of source footage before normalization.
