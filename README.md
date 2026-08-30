# SlopDimension

Anonymous, topic-first realtime chat built with Phoenix LiveView, PubSub, Presence, and PostgreSQL.

## Development

```sh
devenv shell -- mix setup
devenv shell -- dev
```

Create the first administrator from an operator shell:

```sh
devenv shell -- mix run -e 'SlopDimension.Release.create_admin("admin@example.com", "a-password-of-at-least-12-characters")'
```

In a release, invoke the same function with `bin/slop_dimension eval`. Reset an administrator password with `SlopDimension.Release.reset_admin_password/2`.

The public directory is at `/`; the protected control room is at `/admin`.

## RTSP and HLS media feeds

Media is disabled by default. The local `dev` script creates the archive root, starts PostgreSQL and MediaMTX, applies migrations, enables the encoder and coordinator, and launches Phoenix:

```sh
devenv shell -- dev
```

Each active channel owns one continuous RTSP publication at `rtsp://localhost:8554/channels/<slug>` and embeds its stable low-latency HLS feed through the Phoenix application. Message and historical clips are stream-copied through that long-lived publication without replacing the browser player. Generated clips are stored under `var/media` and are available only from the protected admin media page.

Production media nodes must share the same durable POSIX archive mount and set:

```sh
MEDIA_ENABLED=true
MEDIA_ENCODER_ENABLED=true
MEDIA_COORDINATOR_ENABLED=true
MEDIA_ARCHIVE_ROOT=/mnt/slopdimension-media
MEDIA_RTSP_PUBLISH_BASE_URL=rtsp://encoder:secret@mediamtx.internal:8554/channels
MEDIA_RTSP_PUBLIC_BASE_URL=rtsp://media.example.com:8554/channels
MEDIA_FONT_PATH=/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf
MEDIA_ENCODER_CONCURRENCY=1
REACTOR_API_KEY=stored-in-the-deployment-secret-environment
REACTOR_MODEL=reactor/longlive-v2
REACTOR_PYTHON_EXECUTABLE=/app/.venv/bin/python
REACTOR_RENDER_TIMEOUT_MS=300000
VIDEO_STORYBOARD_POOL_SIZE=1
MEDIA_SPEECH_EXECUTABLE=espeak-ng
MTX_AUTHINTERNALUSERS_0_PASS=the-same-publisher-secret
```

Run `uv sync --frozen` when building media encoder nodes so the pinned Reactor Python SDK is available.
The archive root must already exist and be writable. On a multi-node deployment, enable `MEDIA_COORDINATOR_ENABLED` on exactly one node; encoder-only nodes set it to `false` while retaining `MEDIA_ENCODER_ENABLED=true`. Override MediaMTX's publisher password with `MTX_AUTHINTERNALUSERS_0_PASS` and use the same secret in `MEDIA_RTSP_PUBLISH_BASE_URL`. Keep Reactor and publishing credentials plus the MediaMTX control and metrics endpoints private. The exe.dev HTTPS proxy carries the browser HLS endpoint; raw RTSP requires direct network access.

Feed hydration is disabled by default. Set `FEEDS_ENABLED=true` only on a node that should poll configured feed sources; the feed UI and stored feed content remain available while hydration is disabled.

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

Ready to run in production? Please [check our deployment guides](https://phoenix.hexdocs.pm/deployment.html).

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
