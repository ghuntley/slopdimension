# 0010: Use one continuous publisher per channel

- Status: Accepted
- Date: 2026-08-30
- Supersedes: The per-clip publisher lifecycle and idle-loop process in ADR 0007

## Context

Starting a new RTSP publisher for every message clip tears down the MediaMTX source and HLS muxer at each boundary. Browser readers briefly lose the channel even though every clip belongs to one logical broadcast.

## Decision

Each non-archived channel actor owns one long-lived FFmpeg RTSP muxer connected to its stable `channels/:slug` path. Finite FFmpeg feeder processes remux compatible archived MP4 clips to MPEG-TS and write them into the muxer's permanently open input. Timestamp discontinuities are corrected inside that muxer, so changing clips does not replace the RTSP session or browser HLS URL.

The actor still selects and acknowledges clips durably. A feeder completion means FFmpeg exited successfully after its complete output was accepted by the long-lived muxer input; only then does the actor advance live or replay progress. Do not infer completion from accumulated media durations or muxer timestamps, since rounding and discontinuity correction can drift across an unbounded broadcast. Each feeder also has a duration-based watchdog so a hung process cannot strand the channel indefinitely.

Moderation and live-over-idle transitions interrupt only the feeder. A feeder failure preserves the live cursor or safely defers the historical item, while a muxer failure recreates the channel publication and retries the unacknowledged clip. Both paths preserve at-least-once playback.

Historical selection continues to follow ADR 0009. The idle card is scheduled as a finite clip only when the channel has no playable live or historical media.

## Consequences

- Normal clip transitions retain one MediaMTX source, HLS muxer, URL, and browser player.
- Every active channel uses one continuous stream-copy muxer plus at most one finite feeder process.
- Actual process or network failures can recreate a source; ordinary content selection cannot.
- Successful feeder exit is the durable clip boundary; muxer timestamps are stream continuity data, not queue acknowledgements.
- All feed clips must retain the shared H.264 profile, dimensions, frame rate, and video-only encoding contract.

## Rejected Alternatives

- Restart an RTSP publisher per clip: resets downstream sessions at every boundary.
- Replace the browser media URL per clip: turns the feed into a playlist instead of a broadcast.
- Re-encode continuously per channel: normalizes timestamps but wastes substantially more CPU than stream-copy remuxing.
