# 0006: Use property-based testing for domain invariants

- Status: Accepted
- Date: 2026-08-29

## Context

SlopDimension has rules over large input and event spaces: normalization, length validation, bounded ordering, rate windows, ban expiry, archival transitions, and final-admin safeguards. A handful of examples can miss boundary combinations, but randomized UI and process tests can be slow or nondeterministic.

## Decision

Use StreamData as a test-only dependency through `ExUnitProperties`. Apply property-based testing to pure transformations, domain invariants, and deterministic generated operation sequences. Maintain reusable generators under `test/support` for valid and invalid nicknames, channel names, slugs, topics, message bodies, timestamps, and moderation commands.

Properties cover at least these invariants where their corresponding feature exists:

- Slug normalization produces valid, normalized, idempotent output.
- Accepted content satisfies blank and length rules.
- Recent history contains no more than 100 correctly ordered messages from only the requested channel.
- A deterministic rate-limit model never permits more than the configured allowance in a generated window.
- A ban is active exactly when it is neither revoked nor expired.
- Normalized IP hashing is deterministic and persistence never receives a raw IP.
- Generated admin operations cannot disable the acting or final enabled admin.
- Each successful administrative mutation creates exactly one audit event and a failed mutation creates none.

Inject a clock into time-dependent domain code so generated event sequences are deterministic. Use StreamData's normal run count for pure properties and 25 runs for expensive database-backed properties unless evidence justifies another local setting. Preserve shrinking and seed output for reproduction.

Keep example-based ExUnit tests for rendered LiveView flows, authentication, actual PubSub and Presence delivery, database constraint presentation, accessibility, and regression cases. Do not write properties that merely duplicate the implementation or assert trivial type facts.

## Consequences

- Boundary and sequence bugs can be found with compact, reproducible counterexamples.
- Domain code must expose deterministic seams for time and state transitions.
- Generator quality becomes part of test quality and should avoid filtering away difficult inputs.
- Integration behavior still needs focused examples; property testing does not replace the ordinary test pyramid.

## Rejected Alternatives

- Example tests only: insufficient coverage for combinatorial validation and state transitions.
- Property-test every layer: browser, network, and process scheduling properties would be slow and flaky without a clear benefit.
- PropCheck: StreamData integrates directly with ExUnit and is sufficient for the selected scope.
