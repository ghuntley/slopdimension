# 0016: Use an encrypted Codex subscription for moderation inference

- Status: Accepted
- Date: 2026-08-30

## Context

ADR 0014 selected a provider-neutral moderation model configured at runtime. Operators instead
need to connect a ChatGPT account through Codex device authorization and manage the active
moderation model from the authenticated administration area. OAuth refresh credentials are
password-equivalent secrets, rotate during use, and must work across application restarts and
nodes without entering Jido state, telemetry, logs, or audit metadata.

## Decision

Use OpenAI Codex subscription authentication as the sole production inference provider for chat
moderation. An enabled administrator starts the device-code flow from the existing authenticated
moderation console and chooses a model from the application allowlist. A background Oban job polls
the authorization service for at most fifteen minutes. It activates the connection only after the
initiating administrator is reauthorized and the exact production classifier returns a confidently
safe structured decision for a fixed harmless input.

Persist one application-wide inference configuration in PostgreSQL. Encrypt the access token,
rotating refresh token, and ChatGPT account identifier with AES-256-GCM under a dedicated deployment
key and versioned envelope. Do not persist the ID token, account email, device code after a terminal
login state, provider payloads, or model reasoning. Refresh credentials before expiry while holding
the configuration row lock so concurrent nodes cannot reuse a rotating refresh token.

Keep the bounded Jido classifier pool and strict moderation decision schema from ADR 0014. Resolve
credentials only inside the provider adapter and pass only the provider/model label through the Jido
action boundary. Continue to fail closed through the encrypted pending-submission queue whenever the
Codex connection is absent or unhealthy.

Audit successful connection, model change, and disconnection with fixed sanitized reasons. Model
changes must pass the same synthetic check before taking effect. Disconnection attempts remote token
revocation and always erases local credentials, even when revocation fails.

This decision supersedes ADR 0014 only where it requires moderation credentials and model selection
to come from runtime configuration. All admission, privacy, supervision, structured-output, pending
queue, and observability requirements in ADR 0014 remain in force.

## Consequences

- Moderation cannot operate until an administrator connects an eligible Codex subscription.
- PostgreSQL and a dedicated encryption key become part of the credential availability boundary.
- Device authorization is a beta OpenAI capability and may be unavailable until enabled by the
  account or workspace administrator.
- Subscription limits and provider availability can delay or expire pending submissions, but never
  cause unmoderated admission.

## Rejected Alternatives

- Keep API-key fallback: contradicts the requested Codex-only operating model and obscures failures.
- Store a shared OAuth file: complicates multi-node durability and makes database-backed admin
  configuration depend on a shared writable volume.
- Put credentials in the Jido model tuple: Jido observability includes model inputs and could expose
  secrets.
- Activate immediately after token exchange: accepts credentials or models that cannot satisfy the
  production structured-classification contract.
