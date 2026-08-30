---
name: slopdimension-moderation-security
description: Implement or review SlopDimension admin authentication, authorization, audits, tombstones, channel archival, visitor bans, rate limiting, or privacy-safe client-IP handling. Use whenever a change affects moderation authority or sensitive identifiers.
---

# SlopDimension Moderation and Security

Read [ADR 0003](../../../docs/adr/0003-separate-anonymous-visitors-from-admin-accounts.md), [ADR 0004](../../../docs/adr/0004-use-postgresql-as-the-durable-system-of-record.md), [ADR 0005](../../../docs/adr/0005-use-auditable-privacy-preserving-moderation.md), and [ADR 0006](../../../docs/adr/0006-use-property-based-testing-for-domain-invariants.md) before changing authentication or moderation. Read [ADR 0013](../../../docs/adr/0013-separate-durable-media-votes-from-ephemeral-audience-reactions.md) when viewers react to media, [ADR 0014](../../../docs/adr/0014-gate-chat-admission-with-supervised-jido-classification.md) when automated classification or pending submissions are involved, and [ADR 0015](../../../docs/adr/0015-use-passwordless-accounts-to-claim-anonymous-identities.md) when ordinary accounts or visitor identity merges are involved.

## Enforce authority in the domain

- Authenticate admins with enabled database accounts, secure password hashes, and dedicated admin sessions. Enforce authorization in protected routing and again at context mutation boundaries.
- Keep one equal-privilege admin role. Prevent an admin from disabling itself or the final enabled administrator.
- Restrict initial creation and password recovery to operator release tasks; never log or audit passwords, password hashes, reset material, or session secrets.
- Treat public visitor IDs as anonymous continuity, not authentication.
- Keep confirmed-user channel authority separate from administrator moderation authority even when the accounts are linked. Administrator logout removes both authenticated roles but preserves public visitor continuity.
- Never log or audit ordinary-user emails, raw magic links or tokens, email bodies, or provider request and response payloads.

## Make moderation transactional and reviewable

- Commit each successful administrative mutation and exactly one immutable audit event in the same transaction. Failed mutations create no audit event.
- Audit actor, action, target, time, required reason, and sanitized metadata. Do not expose original removed bodies outside authorized audit views.
- Render removed messages as public tombstones while retaining the original body for audit review.
- Archiving removes a channel from public discovery, blocks new messages, notifies connected visitors, and leaves an admin-only read view. Restoration is also audited.
- Ban site-wide by visitor session ID. Default to 24 hours, require a reason, permit custom or permanent expiry, and support revocation or extension. Check bans at connection and mutation boundaries and propagate enforcement immediately.

## Minimize sensitive network data

- Never persist or audit raw IP addresses. Normalize the trusted client address and derive a keyed HMAC with a dedicated deployment secret before storage.
- Accept forwarded client addresses only through explicitly configured trusted proxy behavior. Treat missing or untrusted address data as unavailable rather than guessing.
- Make IP coverage optional because shared addresses can block unrelated visitors.
- Keep message limits per canonical visitor identity at six per ten seconds and channel creation per confirmed account identity at three per hour. Merge source and canonical windows during login so authentication cannot reset a throttle. Keep counters and recent rejection activity supervised but restart-ephemeral.
- Enforce reaction pulse limits by anonymous session without persisting individual pulses. Banned visitors cannot mutate votes or publish bursts.
- A durable reaction may retain the anonymous visitor ID solely for its uniqueness constraint. Browser snapshots, aggregate events, animation events, logs, and audit metadata must not expose that ID or any IP-derived value.
- Preserve durable lineage for merged visitor IDs. Resolve active bans and targeted enforcement through the whole identity lineage without rewriting historical ban or audit attribution.

## Gate new content conservatively

- Apply ADR 0014's family-safe policy to the normalized nickname and message body before they become ordinary persisted content. Only an explicit, confidently safe structured decision passes; ambiguity is a rejection and infrastructure failure never fails open.
- Keep rejected evidence metadata-only. Stable categories, confidence, policy/model version, timing, and keyed fingerprints are allowed; submitted text, raw visitor identity, IP data, prompts, model reasoning, and provider responses are not.
- Permit pre-classification persistence only in the encrypted pending queue: AES-256-GCM, random nonces, versioned envelopes, a dedicated production key, bounded retries, and a fifteen-minute maximum lifetime.
- Recheck bans and channel eligibility before admitting a delayed approval. Delete ciphertext on approval, rejection, lost eligibility, or expiry, and never show pending content to other visitors or administrators.
- Resolve a delayed submission's visitor through current identity lineage before its final eligibility transaction so a concurrent account merge cannot bypass a ban or publish under a stale identity.
- Keep classifier and queue status under the existing authenticated admin routes. Operational views may expose aggregate health and sanitized decisions, but not rejected text or manual overrides unless a later ADR expands scope.

## Test security invariants

Inject a controllable clock into ban and rate-limit logic. Use StreamData generated command sequences to prove expiry/revocation, window boundaries, archive/restore transitions, and final-admin safeguards. Add properties for normalized-IP HMAC determinism, raw-IP non-retention, and the exactly-one-audit-event transaction rule; cap expensive database properties at 25 runs.

Use example tests for login/logout, disabled accounts, route protection, release tasks, audit-view authorization, immediate LiveView enforcement, and trusted-proxy integration. Assert both allowed and denied paths. Run formatting, warning-free compilation, relevant properties, and focused security tests.
