# 0014: Gate chat admission with supervised Jido classification

- Status: Accepted
- Date: 2026-08-30

## Context

Chat text currently becomes a durable message, a realtime room event, and queued video work in one short admission path. Once that transaction commits, later classification cannot prevent the text from reaching readers or the channel feed. Automated moderation therefore has to decide before ordinary message persistence while remaining bounded under provider latency and outages.

SlopDimension also intends to use Jido for later agent workflows. The first integration should establish reusable OTP infrastructure without coupling classifier capacity or state to a particular chat channel. Rejected submissions are sensitive, and retaining their text merely for classifier diagnostics would conflict with the application's privacy-minimizing moderation design.

## Decision

Run one named `SlopDimension.Jido` instance beneath the application supervisor. It owns Jido's task supervisor, registry, agent supervisor, and a bounded application-wide pool of stateless content-classifier AgentServers. Classifier workers accept request-specific data through schema-validated signals and retain only a request identifier and sanitized decision metadata in agent state. They never retain submitted text or visitor identifiers, and runtime debug buffers remain disabled for classifier workers.

Validate and normalize the nickname and message body before classification. Classify both fields together using schema-constrained structured output and a provider-neutral model selected through the `MODERATION_MODEL` runtime setting. The initial policy is family safe and recognizes stable categories for safe content, hate or harassment, sexual content or nudity, violence or threats, self-harm, illegal activity or drugs, personal data, profanity or mature themes, spam or scams, and uncertainty. A submission passes only when the classifier explicitly marks it safe, reports no unsafe flags, and meets the configured confidence threshold. Ambiguous or low-confidence decisions are rejected conservatively.

Make the moderated chat-admission API the sole entry point for creating messages. A confidently safe result may enter the existing transaction that inserts the message, media row, unique encoding job, and sanitized moderation-decision metadata. Broadcast the committed message and playback snapshot only after that transaction succeeds. A rejected result creates metadata-only evidence and never creates a message, media row, encoding job, or public event. Public feedback uses a stable broad category rather than model-generated reasoning.

Give foreground classification a three-second deadline. A timeout, exhausted pool, malformed provider response, missing provider availability, or other transient infrastructure failure may create an encrypted private pending submission and a unique moderation retry job. This queue is the sole exception to the normal rule that unapproved text is not persisted. Encrypt the nickname, body, visitor ID, and IP hash with AES-256-GCM using a versioned envelope, a random nonce, and a production moderation queue key. Retain only non-content routing fields and a keyed content fingerprint in plaintext.

Pending submissions expire after fifteen minutes. A retry decrypts and revalidates the submission under the current policy, and rechecks the visitor ban and channel archive state. Approval atomically creates the normal message and media work, records decision metadata, and deletes the pending ciphertext before broadcasting. Rejection, lost eligibility, or expiry records only sanitized metadata where appropriate and deletes the ciphertext. Transient failures retry with bounded backoff. The initial rate-limit charge is not consumed again during retry.

Decision metadata may include outcome, stable category and flags, confidence, policy and model versions, latency, source, keyed content fingerprint, channel ID, and an accepted message ID. It never includes rejected text, raw visitor identity, IP information, prompts, provider responses, or model reasoning. Logs, Jido signals exposed through observability, telemetry metadata, browser events, and administrative views follow the same restriction.

Expose sanitized classifier pool health, pending count and oldest age, decision counts, broad categories, latency, and error rates in the existing authenticated admin area. This first release does not add manual approval, rejected-text review, appeals, automatic bans, or retroactive classification of historical messages.

This decision extends ADR 0002's persist-then-publish rule, ADR 0004's PostgreSQL system of record, ADR 0005's privacy-preserving moderation, and ADR 0008's transactional media enqueue. It does not supersede them.

## Consequences

- No new chat content can be shown, broadcast, or encoded before it passes the active policy.
- Provider latency is visible to the sender, while transient outages can recover without making queued content public.
- The encrypted queue introduces a tightly bounded sensitive-data store, key-management requirement, expiry worker, and operational queue monitoring.
- A global pool bounds provider concurrency and can serve future moderation entry points without creating one LLM process per channel.
- Conservative uncertainty handling favors safety over false-positive avoidance.
- Provider-neutral configuration permits model changes without changing the admission contract, but production cannot use a fail-open or unmoderated mode.

## Rejected Alternatives

- Classify after message persistence or publication: unsafe text could reach chat or video before removal.
- Fail open when the model is unavailable: violates the mandatory admission guarantee.
- Store pending submissions as ordinary plaintext rows: unnecessarily exposes rejected or unresolved content.
- Retain rejected text for administrator review: conflicts with the selected metadata-only evidence policy.
- Run one classifier actor per channel: fragments global provider capacity and gives stateful channel identity to a stateless decision.
- Parse free-form model prose: makes the enforcement boundary nondeterministic and exposes model-generated explanations.
- Retain pending content indefinitely: increases sensitive-data exposure and could surprise visitors with very late publication.
