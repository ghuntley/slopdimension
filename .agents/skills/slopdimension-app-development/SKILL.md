---
name: slopdimension-app-development
description: Build or change the SlopDimension Phoenix application, including contexts, schemas, routes, LiveViews, validation, persistence, and tests. Use for general product implementation; use the realtime-chat or moderation-security skill as well when work substantially touches those specialist domains.
---

# SlopDimension Application Development

Build the requested behavior within the accepted architecture. Before architectural or cross-context work, read the [ADR index](../../../docs/adr/README.md) and each relevant accepted ADR completely. If implementation needs to contradict one, propose a superseding ADR instead of silently diverging.

Use the `slopdimension-media-streaming` skill as well when work affects message-video encoding, feed delivery, media actors, or archives. Use `slopdimension-user-authentication` for ordinary accounts, account upgrades, identity merges, or account-gated routes.

## Preserve the application shape

- Keep one Phoenix LiveView OTP application named `SlopDimension`, backed by Ecto/PostgreSQL and Bandit.
- Put channel and message rules in `SlopDimension.Chat`, admin identity in `SlopDimension.Accounts`, and bans, moderation, audits, and throttle visibility in `SlopDimension.Moderation`.
- Keep LiveViews responsible for connection state and presentation. Call context APIs for validation, authorization, persistence, and domain transitions; do not query the repository directly from LiveViews.
- For immersive channel pages, keep layout and local reader controls in LiveView, CSS, and hooks while obtaining playback and queue state through `SlopDimension.Media`. LiveView patches must not remount or retarget the continuous HLS iframe.
- For the home television, keep selection URL-addressable and restore only public slugs. Preserve its iframe for updates within a channel; replace it exactly once only for an explicit or archival channel tune.
- Keep the MVP browser-rendered. Do not introduce a public JSON API, private rooms, replies, visitor message edits, or older-history search/pagination unless the user expands scope.

## Honor domain contracts

- Use unique channel slugs and public routes `/` and `/channels/:slug`; keep administrative routes under `/admin`.
- Enforce maxima of 24 characters for nicknames, 50 for channel names, 160 for topics, and 500 for messages. Trim according to changeset rules and reject blank required content.
- Load at most the newest 100 visible messages and return them in deterministic chronological order.
- Keep anonymous visitor identifiers in signed sessions. Treat them as continuity rather than authentication.
- Require a confirmed ordinary user in the router, LiveView session, and `SlopDimension.Chat` context before creating a channel. Persist the creator while leaving legacy channels ownerless and owner management admin-only.
- Persist first, then publish committed representations. Make mutations return explicit success or changeset/domain errors that LiveViews can render.
- Route every new chat message through the moderated admission API required by ADR 0014. Do not expose or call an ungated message insert from LiveViews, workers, seeds, release tasks, or future interfaces.
- For media reactions, keep one replaceable vote per anonymous visitor and media item. Put persistence and current-media validation in `SlopDimension.Media`; keep LiveViews responsible for accessible controls, ephemeral animation, and applying sanitized realtime state.
- Render reactions on both viewing surfaces without remounting the stable HLS iframe. Fullscreen the enclosing video stage when overlays must remain interactive.

## Test at the appropriate boundary

Read [ADR 0006](../../../docs/adr/0006-use-property-based-testing-for-domain-invariants.md) before introducing domain rules or generators. Use StreamData and `ExUnitProperties` for input spaces and deterministic invariants; keep shared generators under `test/support`.

Prefer properties for normalization idempotence, validation boundaries, deterministic ordering, bounded results, and generated pure state transitions. Use ordinary ExUnit examples for rendered LiveViews, authentication flows, database error presentation, accessibility, and known regressions. Use the normal StreamData run count for pure properties and 25 runs for expensive database properties. Preserve failing seeds and shrinking.

Run formatting checks, compile with warnings treated as errors, and run the relevant ExUnit suite. Do not use property tests that duplicate implementation logic or assert trivial facts.
