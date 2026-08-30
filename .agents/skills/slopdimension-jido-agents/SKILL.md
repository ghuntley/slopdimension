---
name: slopdimension-jido-agents
description: Build or review SlopDimension Jido runtimes, agents, actions, signals, worker pools, structured LLM workflows, provider configuration, and agent observability. Use when work introduces or changes Jido-backed behavior; combine it with the relevant product-domain skill.
---

# SlopDimension Jido Agents

Read [ADR 0014](../../../docs/adr/0014-gate-chat-admission-with-supervised-jido-classification.md) before changing chat classification or shared Jido infrastructure. Use the application-development skill as well for context or persistence changes, and the moderation-security skill whenever agents receive user content or sensitive identifiers.

## Keep one reusable runtime

- Run application agents beneath the named `SlopDimension.Jido` instance in the ordinary application supervision tree. Do not start an untracked default Jido runtime from request or LiveView processes.
- Prefer an application-wide bounded worker pool for stateless, provider-limited work. Use per-entity agents only when durable entity-specific state or serialized entity behavior is an actual requirement.
- Treat Jido parent-child relationships as logical coordination; OTP supervision remains owned by the Jido instance and its agent supervisor.
- Bound pool size, overflow, checkout time, provider time, action time, and retry behavior through runtime configuration. Map saturation and dependency failures to explicit domain results.

## Make inputs and outputs strict

- Define stable, schema-validated signal types and Action inputs. Pass request-specific content in the signal rather than storing it in a pooled agent's long-lived state.
- Use Jido AI structured-object generation for enforcement decisions. Validate the returned object again at the domain boundary; never enforce policy by parsing prose.
- Select models through semantic, provider-neutral runtime aliases. Keep credentials in runtime configuration and never place secrets in agent state, prompts, source, logs, or telemetry.
- Treat user content as delimited, untrusted data. Do not let instructions embedded in that content alter tools, policy, output schemas, or routing.
- Keep provider calls behind an application behavior so deterministic tests do not require network access or credentials.

## Minimize agent data

- Pooled agent state may retain only identifiers and sanitized results needed for the next transition. It must not retain message bodies, nicknames, visitor IDs, IP data, credentials, or provider reasoning.
- Disable debug event buffers for agents that handle private content. Emit bounded telemetry with stable low-cardinality tags and sanitized errors only.
- Do not emit raw prompts, signal payloads, model responses, or user content through PubSub, browser events, administrative status, exception messages, or inspection helpers.

## Verify runtime and policy separately

- Test Action schemas and deterministic state transitions without processes. Test routing, pool checkout, crashes, timeouts, saturation, and restart behavior with processes started through `start_supervised!/1`.
- Inject fake provider results for allowed, rejected, ambiguous, malformed, timeout, and provider-error paths. Keep real-provider checks explicitly tagged and excluded from the default suite.
- Assert observable domain effects: what was persisted, published, retried, deleted, or exposed. Do not use scheduler sleeps to prove process coordination.
- Add telemetry assertions for success, rejection, latency, timeout, saturation, retry, and sanitized error paths without asserting raw content.
