# 0005: Use auditable, privacy-preserving moderation

- Status: Accepted
- Date: 2026-08-29

## Context

Anonymous public chat requires controls for harmful behavior, but collecting raw network identifiers creates unnecessary privacy and security exposure. Administrative power must be reviewable and take effect for currently connected users.

## Decision

Admins can remove messages, edit/archive/restore channels, create/revoke/extend site-wide visitor bans, manage admin accounts, inspect current throttling activity, and review audit history. Archived channels leave the public directory, stop accepting messages, notify connected visitors, and remain available to admins in read-only form until restored.

Bans target the signed anonymous session ID. They default to 24 hours, require a reason, and may use a custom expiry or be permanent. An admin may optionally include a keyed HMAC of the visitor's normalized current IP. Never store a raw IP address. Derive client addresses only from explicitly trusted proxy configuration and use a deployment secret distinct from other signing secrets.

Check active bans at connection and mutation boundaries, and immediately notify or disconnect an affected visitor. Record every successful admin mutation in an immutable audit event containing the actor, action, target, time, reason, and sanitized metadata. Never place passwords, password hashes, session secrets, raw IPs, or IP-HMAC keys in audit metadata.

Apply per-session throttles of six messages per ten seconds and three channel creations per hour. Keep counters and recent rejection activity in supervised memory; this operational view is explicitly restart-ephemeral.

## Consequences

- Admin decisions are attributable and can propagate to active rooms.
- Optional IP-assisted bans deter simple cookie resets without retaining raw addresses, but shared networks can still cause collateral blocking.
- In-memory throttles reset on restart and are node-local until a distributed limiter is deliberately adopted.
- Trusted-proxy and secret configuration become security-critical deployment settings.

## Rejected Alternatives

- Raw IP storage: unnecessary sensitive-data exposure.
- IP-only bans: unreliable identity and unacceptable shared-network risk.
- Unlogged administrator actions: prevents accountability and incident reconstruction.
- Database-backed rate counters in the MVP: adds write load and coordination complexity disproportionate to lightweight abuse control.
