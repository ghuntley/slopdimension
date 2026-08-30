# Architecture Decision Records

Architecture Decision Records (ADRs) capture durable technical decisions for SlopDimension. Accepted ADRs remain historical records; a later decision supersedes an earlier ADR instead of rewriting it.

| ADR | Status | Decision |
| --- | --- | --- |
| [0001](0001-use-phoenix-liveview-modular-monolith.md) | Accepted | Use a Phoenix LiveView modular monolith |
| [0002](0002-use-pubsub-and-presence-for-realtime-chat.md) | Accepted | Use PubSub and Presence for realtime chat |
| [0003](0003-separate-anonymous-visitors-from-admin-accounts.md) | Accepted | Separate anonymous visitors from admin accounts |
| [0004](0004-use-postgresql-as-the-durable-system-of-record.md) | Accepted | Use PostgreSQL as the durable system of record |
| [0005](0005-use-auditable-privacy-preserving-moderation.md) | Accepted | Use auditable, privacy-preserving moderation |
| [0006](0006-use-property-based-testing-for-domain-invariants.md) | Accepted | Use property-based testing for domain invariants |
| [0007](0007-use-a-shared-rtsp-server-with-channel-actors.md) | Accepted | Use a shared RTSP server with per-channel actors |
| [0008](0008-archive-message-video-on-a-shared-filesystem.md) | Accepted | Encode asynchronously and archive on a shared filesystem |
| [0009](0009-use-persisted-random-historical-replay.md) | Accepted | Use persisted, channel-isolated random historical replay |
| [0010](0010-use-one-continuous-publisher-per-channel.md) | Accepted | Keep one continuous RTSP publisher per channel |
| [0011](0011-expose-durable-viewer-playback-state.md) | Accepted | Expose durable, sanitized playback state to channel viewers |
| [0012](0012-use-url-addressable-home-television-tuning.md) | Accepted | Use URL-addressable home television tuning |
| [0013](0013-separate-durable-media-votes-from-ephemeral-audience-reactions.md) | Accepted | Separate durable media votes from ephemeral audience reactions |
| [0014](0014-gate-chat-admission-with-supervised-jido-classification.md) | Accepted | Gate chat admission with supervised Jido classification |
| [0015](0015-use-passwordless-accounts-to-claim-anonymous-identities.md) | Accepted | Use passwordless accounts to claim anonymous identities |
| [0016](0016-use-codex-subscription-for-moderation-inference.md) | Accepted | Use an encrypted Codex subscription for moderation inference |
| [0017](0017-ingest-family-safe-rss-stories-as-channel-video.md) | Accepted | Ingest family-safe RSS stories as channel video |
| [0018](0018-use-webrtc-first-playback-with-hls-fallback.md) | Accepted | Use WebRTC-first playback with HLS fallback |
| [0019](0019-use-source-adapters-for-default-feed-channels.md) | Accepted | Use source adapters for default feed channels |
| [0020](0020-generate-message-video-with-reactor.md) | Accepted | Generate message video with Reactor |
| [0021](0021-add-meme-narration-and-audio-to-reactor-video.md) | Accepted | Add meme narration and audio to Reactor video |
| [0022](0022-standardize-feral-eight-second-storyboards.md) | Accepted | Standardize feral eight-second storyboards |
| [0023](0023-layer-channel-creative-direction-over-video-storyboards.md) | Accepted | Layer channel creative direction over video storyboards |
