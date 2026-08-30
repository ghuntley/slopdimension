#!/usr/bin/env python3
"""Render one validated LongLive storyboard without logging content or credentials."""

import asyncio
import json
import os
import sys

from reactor_sdk import Reactor


MODEL = os.environ.get("REACTOR_MODEL", "reactor/longlive-v2")


async def render(storyboard_path: str, output_path: str) -> None:
    with open(storyboard_path, "r", encoding="utf-8") as handle:
        storyboard = json.load(handle)

    api_key = os.environ["REACTOR_API_KEY"]
    reactor = Reactor(model_name=MODEL, api_key=api_key)
    complete = asyncio.Event()
    target_chunks = int(storyboard["target_chunks"])

    def on_message(message):
        if not isinstance(message, dict):
            return
        message_type = message.get("type")
        data = message.get("data", {})
        if message_type == "chunk_complete" and int(data.get("session_chunk", -1)) >= target_chunks - 1:
            complete.set()

    reactor.on("message", on_message)

    try:
        await reactor.connect()
        await reactor.send_command("set_seed", {"seed": int(storyboard["seed"])})

        beats = storyboard["beats"]
        await reactor.send_command("set_shot", {"prompt": beats[0]["prompt"]})

        for beat in beats[1:]:
            command = "schedule_scene_cut" if beat["kind"] == "cut" else "schedule_shot"
            await reactor.send_command(
                command,
                {"prompt": beat["prompt"], "at_session_chunk": int(beat["at_chunk"])},
            )

        await reactor.send_command("start", {})
        await asyncio.wait_for(complete.wait(), timeout=180)

        # Keep the model generating until the recording boundary has closed and
        # Reactor has made every segment downloadable. Pausing first can leave
        # the recording playlist returning HTTP 202 forever because media time
        # no longer advances.
        await reactor.download_recording(output_path, ready_timeout=180)
        await reactor.send_command("pause", {})
    finally:
        # Cleanup must never mask the render result or keep the owning OS
        # process alive beyond the Elixir worker's timeout.
        try:
            await asyncio.wait_for(reactor.disconnect(), timeout=10)
        except Exception:
            pass


def error_code(error: Exception) -> str:
    text = type(error).__name__.lower() + " " + str(error).lower()
    if "401" in text or "auth" in text:
        return "authentication_failed"
    if "402" in text or "billing" in text or "credit" in text:
        return "billing_unavailable"
    if "429" in text or "rate" in text:
        return "rate_limited"
    if "content" in text or "moderation" in text:
        return "content_rejected"
    if "timeout" in text:
        return "renderer_timeout"
    return "renderer_failed"


def main() -> int:
    try:
        asyncio.run(render(sys.argv[1], sys.argv[2]))
        print(json.dumps({"ok": True}))
        return 0
    except Exception as error:
        print(json.dumps({"error": error_code(error)}))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
