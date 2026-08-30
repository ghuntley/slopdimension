# 0015: Use passwordless accounts to claim anonymous identities

- Status: Accepted
- Date: 2026-08-30

## Context

SlopDimension should remain immediately usable without registration, but creating a public channel now requires a durable, verified identity. Registration must feel like an upgrade of the visitor already using the site rather than the creation of an unrelated persona. Repeat login also has to reconcile activity from another anonymous browser without allowing authentication to erase bans, reset throttles, duplicate durable votes, or bypass a pending moderation decision.

The application already has password-authenticated administrator accounts and signed-session visitor IDs. Ordinary users need different authority from both: an email account proves control of an account, a visitor ID remains the public continuity key for chat and reactions, and an administrator session grants moderation authority. Linking these identities must not collapse their authorization boundaries.

## Decision

Add optional ordinary user accounts under `SlopDimension.Accounts`. Authenticate them with one non-enumerating “Continue with email” flow using a single-use magic link. Normalize email addresses case-insensitively, store only token digests, expire login links after fifteen minutes, and keep user sessions valid for fourteen days. Deliver production links through Resend using `Req`; require deployment-provided sender and API-key configuration. Never expose emails publicly or place raw links, tokens, provider request bodies, or provider responses in logs or audit metadata.

An unconfirmed account cannot create a channel. Consume the first valid link in a transaction that confirms the account and claims the anonymous visitor ID and nickname from the browser opening the link. Do not bind an identity merely because somebody submitted an email address. Tell the recipient to open the link in the originating browser when they want that browser's identity claimed.

Give every confirmed user one canonical public visitor ID. On repeat login from an unclaimed anonymous browser, transactionally merge its durable activity into that canonical identity. Reassign messages while preserving their stored historical nicknames. For duplicate votes on the same media item, retain the most recently updated vote with a deterministic ID tie-breaker and publish corrected aggregate state for affected current media. Merge restart-ephemeral throttle windows as well.

Retain durable lineage from each merged visitor ID to the user. Ban checks, new mutations, delayed moderation admission, targeted enforcement, and identity-derived rate limits resolve through this lineage, so login cannot shed an active ban or race an unsafe queued submission into publication. Preserve historical ban and audit records rather than rewriting their attribution. Make merge operations locked and idempotent. If a browser identity already belongs to another user, switch to the authenticated account without merging the two users' records.

Require a confirmed user at both router and `SlopDimension.Chat` context boundaries for channel creation. Record that user as the channel creator. Existing channels remain ownerless because their anonymous creators were never recorded. Ownership is attribution for this release; channel editing, archival, and restoration remain administrator-only. Keep the existing limit of three channel creations per hour, keyed by the canonical account identity.

Keep administrator and user authority distinct within one request scope. Link every administrator to an ordinary user with the same normalized email, provisioning or linking that user during administrator creation or successful login. Administrator login establishes both sessions. Administrator logout removes both authenticated roles while preserving the canonical visitor ID and nickname as anonymous browser continuity. Disabling an administrator removes moderation authority but does not disable the linked ordinary user.

Anonymous visitors continue to watch, chat, and react without registration. Registered nicknames persist on the user and follow authenticated sessions across devices. Signing out removes account authority but retains the canonical public visitor identity in that browser. Email changes, account deletion, passwords, OAuth, passkeys, public profiles, and owner self-management are deferred.

This decision supersedes ADR 0003 only where that ADR deferred ordinary user accounts. ADR 0003's separation of anonymous continuity from authentication and its dedicated administrator authority remain in force. This decision extends ADR 0013 by canonicalizing durable reaction identity and extends ADR 0014 by resolving queued submissions and ban checks through durable identity lineage.

## Consequences

- Viewing and participation remain low-friction, while channel creation has verified and durable attribution.
- A first confirmation preserves the intended browser identity without allowing an arbitrary email submission to attach somebody else's visitor history.
- Cross-device login can consolidate activity, but the merge path becomes a security-sensitive transaction spanning chat, reactions, moderation lineage, and ephemeral throttles.
- Magic-link delivery introduces Resend availability and configuration as dependencies for login, while avoiding password storage and recovery workflows.
- Legacy channels remain deliberately ownerless, and ordinary ownership does not grant moderation authority.

## Rejected Alternatives

- Email and password accounts: add password verification, recovery, and credential-stuffing exposure without improving the selected upgrade flow.
- OAuth-only accounts: make account access depend on external identity providers and disclose more provider relationship than a private email link requires.
- Treat registration as a fresh identity: discards the continuity users expect when upgrading and can evade existing moderation state.
- Keep account and visitor activity permanently separate: prevents portable reactions, nicknames, and moderation continuity across devices.
- Rewrite or discard bans during merge: allows authentication to become a moderation bypass.
- Let administrator identity directly own channels: couples public ownership to privileged moderation authority.
