---
name: slopdimension-user-authentication
description: Build or review SlopDimension ordinary user accounts, email magic links, sessions, anonymous-account upgrades, visitor identity merges, account profiles, channel ownership, or user-authenticated routes. Do not use for administrator-only authentication changes without an ordinary-user concern.
---

# SlopDimension User Authentication

Read [ADR 0003](../../../docs/adr/0003-separate-anonymous-visitors-from-admin-accounts.md), [ADR 0005](../../../docs/adr/0005-use-auditable-privacy-preserving-moderation.md), [ADR 0006](../../../docs/adr/0006-use-property-based-testing-for-domain-invariants.md), and [ADR 0015](../../../docs/adr/0015-use-passwordless-accounts-to-claim-anonymous-identities.md) before changing ordinary authentication. Read ADR 0013 for reaction merges and ADR 0014 for pending moderated content. Also use the app-development skill for product changes and moderation-security whenever identity lineage, bans, rate limits, or administrator linking changes.

## Keep identities and authority distinct

- Treat the signed-session visitor ID as public continuity, the confirmed user as channel-creation authority, and the enabled administrator as moderation authority. Linking them never grants one role the other's permissions.
- Carry optional user and admin identities in the request and LiveView scope. Enforce authenticated routes at the router and matching LiveView `on_mount`, then enforce authorization again in context mutations.
- Require a confirmed user scope for every new channel and persist its creator. Do not infer ownership for legacy channels or grant owners administrative channel controls.
- Persist a registered nickname on the user and use the account's canonical visitor ID after login. Signing out removes authenticated roles but retains that public identity and nickname in the browser.

## Protect magic-link authentication

- Provide one non-enumerating email entry flow for first confirmation and repeat login. Normalize emails case-insensitively and never expose them publicly.
- Store only token digests, make links single-use, expire them after fifteen minutes, and revoke outstanding confirmation tokens when first confirmation succeeds. Keep user sessions bounded to fourteen days.
- Deliver production links through Resend with `Req` and injectable configuration. Never log or audit raw tokens, links, email bodies, provider request bodies, or provider responses; sanitize transport failures.
- Apply the configured per-visitor and keyed-email request limits before delivery. Do not persist a raw email merely for throttling or reveal whether an account exists through responses or timing-dependent branches that can reasonably be equalized.
- Claim a visitor identity only when a valid first-confirmation link is consumed. Never trust the browser that requested a link as proof that the email owner chose that identity.

## Merge anonymous activity safely

- Lock the target user and make identity merges transactional and idempotent. Refuse cross-user merges; switch sessions without changing either user's records when the source identity already belongs to another account.
- Reassign messages to the canonical visitor ID without rewriting their stored nickname or body. Collapse reaction conflicts by latest update with a deterministic ID tie-breaker, then publish corrected aggregate state for affected current media.
- Preserve durable source-to-user lineage. Resolve chat, reactions, bans, targeted events, delayed moderation submissions, and future identity-keyed mutations to the canonical identity.
- Merge in-memory rate windows instead of granting fresh capacity. Preserve historical ban and audit attribution while ensuring every active ban for a source identity still applies to its canonical account.
- Renew the browser session and disconnect old LiveSockets after authentication changes. Make reconnect hydration idempotent so the identity switch cannot duplicate messages, Presence entries, or reaction deltas.

## Link administrators without combining roles

- Give each administrator one linked ordinary user by normalized email. Link an existing user or provision one during administrator creation or successful login.
- Administrator login establishes both roles. Administrator logout removes both roles while preserving visitor continuity. Disabling an administrator does not disable the ordinary user.
- Do not merge activity owned by a different signed-in user merely because an administrator authenticates in the same browser.

## Verify the security boundary

Use properties for token expiry and one-time consumption, merge idempotence, reaction conflict ordering, canonical resolution, and rate-window preservation. Use database examples for concurrent callbacks, cross-user refusal, active-ban inheritance, pending moderation races, legacy channels, and creator attribution. Use controller and LiveView tests for non-enumerating responses, route redirects, confirmation, login/logout, profile persistence, and dual admin/user sessions. Use multi-context browser validation for first-browser claims and cross-device merges without exposing email or token material in test output.
