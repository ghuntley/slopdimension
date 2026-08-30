# 0012: Use URL-addressable home television tuning

- Status: Accepted
- Date: 2026-08-30

## Context

The public home page needs to behave like a television: it should show one channel, let a viewer tune between public channels, restore the last selection, and enter the selected channel's chat. Tuning must not be confused with the finite clip transitions that make up a channel's continuous broadcast.

## Decision

Represent the home television selection as `/?channel=:slug`. CH+/CH− wrap through non-archived channels in stable alphabetical order, and the guide can patch directly to a channel. A browser stores the last valid slug locally and asks LiveView to resolve it when `/` has no channel query. Until that resolution, render a tuning screen rather than connecting to an arbitrary stream.

Treat an explicit channel selection as a reader handoff: replace the home iframe once so it leaves the old channel HLS URL and attaches to the new stable channel HLS URL. Query patches, guide changes, Presence updates, and playback metadata updates within a selection must preserve the iframe. Tuning never changes actor state, muxers, clip ordering, or replay scheduling.

Track the home viewer in the selected channel's existing Presence topic. Untrack before tuning away and track after resolving the new public channel. Playback snapshot events include their channel ID so a delayed event from the previous subscription can be ignored.

If the selected channel is archived, tune to the next public channel using the same ordering. Show no signal when no public channel remains. The Chat control navigates to the existing `/channels/:slug` room; chat is not duplicated on the home page.

## Consequences

- A selected channel is shareable and browser history reflects channel changes without full-page reloads.
- Viewer counts include home television watchers and visitors inside the channel room.
- User-directed tuning intentionally reconnects one browser reader; ordinary content transitions remain continuous.
- Channel numbers are display positions and can change when the public directory changes.

## Rejected Alternatives

- Keep selection only in JavaScript: channel choices would not be shareable or recoverable through browser navigation.
- Embed chat on the home page: duplicates the channel room and complicates Presence and form ownership.
- Auto-play the first channel before reading local storage: creates an unnecessary reader connection and visible double tune.
- Let browsers control actor scheduling: violates the shared broadcast model.
