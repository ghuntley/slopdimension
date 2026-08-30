# 0001: Use a Phoenix LiveView modular monolith

- Status: Accepted
- Date: 2026-08-29

## Context

SlopDimension needs server-rendered public and administrative interfaces, durable data, and low-latency room updates. The first release is one product maintained and deployed as a unit. Splitting it into services or maintaining a separate browser API would add operational and consistency costs without serving a current client requirement.

## Decision

Build one Elixir OTP application named `SlopDimension` using Phoenix, LiveView, Ecto with PostgreSQL, and Bandit. Organize domain behavior into three contexts:

- `SlopDimension.Chat` owns channels, messages, recent history, and public chat rules.
- `SlopDimension.Accounts` owns administrator authentication and account lifecycle.
- `SlopDimension.Moderation` owns bans, moderation actions, audit events, and throttling visibility.

LiveViews call context APIs rather than querying repositories or implementing domain rules directly. The MVP exposes server-rendered browser routes and does not expose a public JSON API.

## Consequences

- Domain boundaries remain explicit while deployment and transactions stay simple.
- LiveView can share validation and authorization behavior with the contexts.
- Future external clients will require a deliberately designed API rather than depending on UI internals.
- Context boundaries must be reviewed so the monolith does not degrade into coupled web-layer code.

## Rejected Alternatives

- Separate chat, identity, and moderation services: premature operational complexity and distributed consistency concerns.
- A JavaScript SPA backed by a JSON API: duplicates state-management and interface work not needed by the MVP.
- Raw Phoenix Channels as the primary browser UI: requires more client code while LiveView already satisfies the interaction model.
