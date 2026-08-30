---
name: playwright-validation
description: Validate local or remote web application behavior in a real Chromium browser with Playwright. Use for UI regressions, interaction checks, responsive layouts, browser console failures, accessibility-oriented selector checks, screenshots, and end-to-end acceptance evidence; do not use when a unit or request-level test fully covers the behavior.
---

# Playwright Validation

Validate the user-visible outcome, not merely page load. Prefer stable roles, labels, and application-owned DOM IDs over CSS structure or mutable text.

## Run a validation

1. Confirm the target server is reachable from the same environment that will run Playwright. Start it only when the task authorizes that action.
2. Write a small JSON plan in `/tmp` and run `scripts/validate <plan.json>`. The wrapper enters a repo's devenv automatically when needed. See `scripts/validate --help` for the schema and supported actions.
3. Exercise the complete reported workflow. Include an outcome assertion after every material interaction.
4. Treat uncaught page errors and unexpected browser console errors as failures. Use `allowConsoleErrors` only for a known, narrowly matched third-party error.
5. Inspect the failure screenshot and trace named in the command output before changing application code. Re-run the same plan after the fix.

Use a fresh browser context by default so anonymous/session behavior is realistic. Set `storageState` only when validation explicitly requires a prepared authenticated state. Never embed credentials in the skill, committed plans, screenshots, or output.

For responsive work, run separate plans at the important viewport widths. For realtime work, use a purpose-built Playwright test when multiple simultaneous pages are required; keep it temporary unless the browser test provides durable regression value beyond the project’s integration suite.

For live audience interactions, validate tap and press-and-hold behavior in simultaneous pages, assert that remote sessions receive the visible effect and aggregate update, and verify reduced-motion behavior. When overlays belong to a video stage, exercise fullscreen and confirm the controls remain usable without replacing the player iframe or incrementing navigation count.

Use a `hold` plan step with a selector and bounded `ms` duration for press-and-hold controls; assert the resulting state or animation after releasing it.

Use `hover` steps for hover-revealed controls and assert both the resting and revealed states; do not substitute a screenshot for the interaction.

Use a step's `frame` selector for embedded applications. For media or other time-based state, capture a browser expression, wait a bounded interval, and compare the later value to the capture. Capture and compare navigation counts when the acceptance criterion forbids reloads.

Report the exercised URL, observable assertions, browser/page errors, and artifact paths. A screenshot alone is not evidence that an interaction worked.
