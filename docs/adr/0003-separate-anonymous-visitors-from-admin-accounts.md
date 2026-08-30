# 0003: Separate anonymous visitors from admin accounts

- Status: Accepted
- Date: 2026-08-29

## Context

Public chat should require no registration, while moderation actions require attributable, revocable, durable identities. Treating anonymous nicknames as secure identities would enable impersonation, while forcing all visitors to register would undermine the product goal.

## Decision

Give each ordinary visitor a cryptographically random public identifier in a signed browser session. Generate an editable nickname and render a stable session-derived color or short suffix so duplicate nicknames remain distinguishable. Clearing browser state creates a new anonymous identity; the identifier is continuity, not proof of identity.

Administrators use separate database-backed accounts with unique normalized emails, securely hashed passwords, enabled/disabled status, and session-based authentication. Admin authorization is enforced at router and context boundaries. All admins have the same role in the MVP.

Provide an operator-only release task to create the first admin and reset admin passwords. Logged-in admins can create or disable other admins, but cannot disable themselves or the final enabled administrator. Email invitation and password-reset delivery are outside the MVP.

## Consequences

- Visitors can participate immediately without an account database record.
- Admin actions can be attributed and access can be revoked.
- Anonymous visitors can evade session-only controls by clearing browser data, so bans are mitigations rather than strong identity enforcement.
- Admin sessions and visitor sessions must use distinct authentication and authorization paths.

## Rejected Alternatives

- Anonymous administration through a shared secret: provides no individual attribution or revocation.
- Registered accounts for every visitor: adds friction and account lifecycle scope contrary to the anonymous-chat goal.
- External OAuth/OIDC for the MVP: introduces provider configuration and availability dependencies before they are needed.
