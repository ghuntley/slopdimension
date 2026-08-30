defmodule SlopDimensionWeb.ChannelLive do
  use SlopDimensionWeb, :live_view

  alias SlopDimension.Chat
  alias SlopDimension.Media
  alias SlopDimension.Moderation
  alias SlopDimensionWeb.LiveReactions
  alias SlopDimensionWeb.Presence

  @impl true
  def mount(%{"slug" => slug}, session, socket) do
    visitor = %{
      id: session["visitor_id"],
      nickname: session["nickname"],
      ip_hash: session["ip_hash"]
    }

    case Chat.get_public_channel_by_slug(slug) do
      nil -> {:ok, socket |> put_flash(:error, "Channel not found.") |> push_navigate(to: ~p"/")}
      channel -> mount_channel(socket, channel, visitor)
    end
  end

  defp mount_channel(socket, channel, visitor) do
    ban = Moderation.active_ban(visitor.id, visitor.ip_hash)
    messages = Chat.recent_messages(channel)
    playback = Media.playback_snapshot(channel.id)
    channels = Chat.list_channels()

    socket =
      socket
      |> assign(:channel, channel)
      |> assign(:visitor, visitor)
      |> assign(:ban, ban)
      |> assign(:participant_count, 0)
      |> assign(:participants, [])
      |> assign(:page_title, channel.name)
      |> assign(:active_panel, :chat)
      |> assign(:drawer_open?, true)
      |> assign(:channel_count, length(channels))
      |> assign(:channel_number, Chat.public_channel_number(channel))
      |> assign(:channel_numbers, channel_numbers(channels))
      |> assign(:previous_channel, Chat.next_public_channel(channel, :previous))
      |> assign(:next_channel, Chat.next_public_channel(channel, :next))
      |> assign(:now_playing, playback.now_playing)
      |> assign(:playback_kind, playback.playback_kind)
      |> assign(:queue_count, playback.queue_count)
      |> assign(:pending_submission_count, 0)
      |> assign(:message_form, to_form(Chat.change_message()))
      |> assign(:media_enabled, Media.enabled?())
      |> assign(:rtsp_url, Media.public_rtsp_url(channel))
      |> assign(
        :hls_path,
        Media.hls_path(channel) |> String.replace_suffix("/index.m3u8", "/")
      )
      |> LiveReactions.hydrate(playback.now_playing, visitor)
      |> stream_configure(:queue, dom_id: fn item -> "queue-#{item.id}" end)
      |> stream_configure(:channel_guide, dom_id: fn item -> "channel-guide-#{item.id}" end)
      |> stream(:messages, messages)
      |> stream(:queue, playback.queue)
      |> stream(:channel_guide, channels)

    socket =
      if connected?(socket) do
        Phoenix.PubSub.subscribe(SlopDimension.PubSub, Media.playback_topic(channel.id))

        latest_playback = Media.playback_snapshot(channel.id)

        socket =
          socket
          |> assign(:now_playing, latest_playback.now_playing)
          |> assign(:playback_kind, latest_playback.playback_kind)
          |> assign(:queue_count, latest_playback.queue_count)
          |> stream(:queue, latest_playback.queue, reset: true)
          |> LiveReactions.hydrate(latest_playback.now_playing, visitor)

        if is_nil(ban) do
          topic = Chat.room_topic(channel)
          Phoenix.PubSub.subscribe(SlopDimension.PubSub, topic)
          Phoenix.PubSub.subscribe(SlopDimension.PubSub, Chat.visitor_topic(visitor.id))

          {:ok, _} =
            Presence.track(self(), topic, visitor.id, %{
              nickname: visitor.nickname,
              joined_at: System.system_time(:second)
            })

          presence = Presence.list(topic)

          socket
          |> assign(:participant_count, map_size(presence))
          |> assign(:participants, participant_names(presence))
        else
          socket
        end
      else
        socket
      end

    {:ok, socket}
  end

  @impl true
  def handle_event("validate", %{"message" => attrs}, socket) do
    form =
      Chat.change_message(%SlopDimension.Chat.Message{}, attrs)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, :message_form, form)}
  end

  def handle_event("send", %{"message" => attrs}, socket) do
    visitor = socket.assigns.visitor

    with nil <- socket.assigns.ban,
         nil <- socket.assigns.channel.archived_at,
         {:ok, message} when is_struct(message, SlopDimension.Chat.Message) <-
           Chat.create_message(
             socket.assigns.channel,
             visitor.id,
             visitor.ip_hash,
             Map.put(attrs, "nickname", visitor.nickname)
           ) do
      Chat.broadcast_message(message)
      {:noreply, assign(socket, :message_form, to_form(Chat.change_message()))}
    else
      %SlopDimension.Moderation.Ban{} ->
        {:noreply, put_flash(socket, :error, "You are banned from posting.")}

      %DateTime{} ->
        {:noreply, put_flash(socket, :error, "This channel is archived.")}

      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "You are sending too quickly. Pause for a moment.")}

      {:error, :archived} ->
        {:noreply, put_flash(socket, :error, "This channel is archived.")}

      {:error, :feed_only} ->
        {:noreply, put_flash(socket, :error, "This channel is published from its news feed.")}

      {:error, :banned} ->
        {:noreply, put_flash(socket, :error, "You are banned from posting.")}

      {:ok, {:queued, _pending}} ->
        {:noreply,
         socket
         |> update(:pending_submission_count, &(&1 + 1))
         |> assign(:message_form, to_form(Chat.change_message()))
         |> put_flash(
           :info,
           "Held privately for a safety check. It will publish only if approved."
         )}

      {:error, {:moderated, category}} ->
        form =
          Chat.change_message(%SlopDimension.Chat.Message{}, attrs)
          |> Map.put(:action, :validate)
          |> to_form()

        {:noreply,
         socket
         |> assign(:message_form, form)
         |> put_flash(:error, moderation_message(category))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :message_form, to_form(changeset))}

      {:error, _reason} ->
        {:noreply,
         put_flash(socket, :error, "Moderation is unavailable. Your message was not published.")}
    end
  end

  def handle_event("select_panel", %{"panel" => panel}, socket) when panel in ["chat", "queue"] do
    {:noreply, assign(socket, :active_panel, String.to_existing_atom(panel))}
  end

  def handle_event("toggle_drawer", _params, socket) do
    {:noreply, assign(socket, :drawer_open?, !socket.assigns.drawer_open?)}
  end

  def handle_event("react", params, socket) do
    LiveReactions.react(socket, socket.assigns.channel.id, socket.assigns.visitor, params)
  end

  @impl true
  def handle_info({:message_created, message}, socket),
    do: {:noreply, stream_insert(socket, :messages, message)}

  def handle_info({:message_deleted, message}, socket),
    do: {:noreply, stream_insert(socket, :messages, message)}

  def handle_info({:channel_state, channel}, socket),
    do: {:noreply, assign(socket, :channel, channel)}

  def handle_info({:banned, ban}, socket), do: {:noreply, assign(socket, :ban, ban)}

  def handle_info({:moderation_result, _pending_id, :published, _category}, socket) do
    {:noreply,
     socket
     |> decrement_pending()
     |> put_flash(:info, "Your held message passed the safety check and is now live.")}
  end

  def handle_info({:moderation_result, _pending_id, outcome, category}, socket)
      when outcome in [:rejected, :expired, :ineligible] do
    message =
      case outcome do
        :rejected ->
          moderation_message(category)

        :expired ->
          "A held message expired without publishing."

        :ineligible ->
          "A held message could not be published because posting is no longer available."
      end

    {:noreply, socket |> decrement_pending() |> put_flash(:error, message)}
  end

  def handle_info(
        {:media_reaction_delta, channel_id, media_id, delta, voter_id, reaction},
        socket
      )
      when channel_id == socket.assigns.channel.id do
    {:noreply, LiveReactions.apply_delta(socket, media_id, delta, voter_id, reaction)}
  end

  def handle_info(
        {:media_reaction_delta, _channel_id, _media_id, _delta, _voter_id, _reaction},
        socket
      ),
      do: {:noreply, socket}

  def handle_info({:media_reaction_burst, channel_id, media_id, reaction, pulses}, socket)
      when channel_id == socket.assigns.channel.id do
    {:noreply, LiveReactions.push_burst(socket, media_id, reaction, pulses)}
  end

  def handle_info({:media_reaction_burst, _channel_id, _media_id, _reaction, _pulses}, socket),
    do: {:noreply, socket}

  def handle_info({:playback_snapshot, channel_id, snapshot}, socket)
      when channel_id == socket.assigns.channel.id do
    socket =
      socket
      |> assign(:now_playing, snapshot.now_playing)
      |> assign(:playback_kind, snapshot.playback_kind)
      |> assign(:queue_count, snapshot.queue_count)
      |> stream(:queue, snapshot.queue, reset: true)
      |> LiveReactions.hydrate(snapshot.now_playing, socket.assigns.visitor)

    {:noreply, socket}
  end

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    count = Presence.list(Chat.room_topic(socket.assigns.channel)) |> map_size()
    presence = Presence.list(Chat.room_topic(socket.assigns.channel))

    {:noreply,
     socket
     |> assign(:participant_count, count)
     |> assign(:participants, participant_names(presence))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} variant={:immersive}>
      <div
        id="channel-stage"
        phx-hook="ChannelIntro"
        class="relative isolate h-dvh overflow-hidden bg-[#17131d]"
      >
        <div id="channel-media" class="absolute inset-0 overflow-hidden bg-[#17131d]">
          <div
            :if={@media_enabled}
            id="channel-media-player"
            phx-hook="BroadcastPlayer"
            phx-update="ignore"
            data-fullscreen-control="#player-fullscreen-toggle"
            data-fullscreen-target="#channel-media"
            class="absolute inset-0"
          >
            <iframe
              data-transport="hls"
              src={@hls_path <> "?controls=false&muted=true&autoplay=true&playsinline=true&disablepictureinpicture=true"}
              title={"HLS fallback video feed for #{@channel.name}"}
              class="channel-stage-player absolute left-1/2 top-1/2 max-w-none -translate-x-1/2 -translate-y-1/2 border-0 bg-black opacity-0 transition-opacity duration-150"
              allow="autoplay; fullscreen"
              allowfullscreen
            ></iframe>
            <iframe
              data-transport="webrtc"
              src={"/media/webrtc/channels/#{@channel.slug}/?controls=false&muted=true&autoplay=true&playsinline=true&disablepictureinpicture=true"}
              title={"WebRTC live video feed for #{@channel.name}"}
              class="channel-stage-player absolute left-1/2 top-1/2 max-w-none -translate-x-1/2 -translate-y-1/2 border-0 bg-black transition-opacity duration-150"
              allow="autoplay; fullscreen"
              allowfullscreen
            ></iframe>
          </div>
          <div
            :if={!@media_enabled}
            id="media-unavailable-state"
            class="absolute inset-0 bg-[radial-gradient(circle_at_40%_35%,#513b6d_0%,#201827_40%,#0c0a0f_100%)]"
          >
          </div>
          <.media_reactions
            id="channel"
            now_playing={@now_playing}
            counts={@reaction_counts}
            viewer_reaction={@viewer_reaction}
            controls_class="bottom-[calc(52dvh+1rem)] left-1/2 -translate-x-1/2 lg:bottom-5 lg:left-[calc(50%-12rem)]"
          />
        </div>

        <div class="pointer-events-none absolute inset-0 bg-black/30"></div>
        <div class="pointer-events-none absolute inset-0 bg-[linear-gradient(180deg,rgba(0,0,0,.65)_0%,transparent_28%,transparent_60%,rgba(0,0,0,.72)_100%)]">
        </div>

        <header class="pointer-events-none absolute inset-x-0 top-0 z-40 flex items-start justify-between gap-3 p-3 sm:p-5">
          <div
            id="now-playing-card"
            class="max-w-[min(72vw,34rem)] rounded-2xl border-2 border-black bg-[#ead9eb]/90 px-4 py-3 text-[#17131d] shadow-[4px_4px_0_#000] backdrop-blur-md"
          >
            <div class="flex items-center gap-2 text-[10px] font-black uppercase tracking-[0.22em]">
              <span class="size-2 animate-pulse rounded-full bg-fuchsia-600"></span>
              <span>{if @now_playing, do: "Playing #{@playback_kind}", else: "Live channel"}</span>
            </div>
            <%= if @now_playing do %>
              <span
                :if={@now_playing.render_kind == "ai_visualization"}
                id="ai-visualization-badge"
                class="mt-2 inline-flex rounded-full bg-fuchsia-700 px-2 py-1 text-[9px] font-black uppercase tracking-wider text-white"
              >AI-generated visualization</span>
              <p class="mt-1 line-clamp-2 text-sm font-bold leading-snug sm:text-base">
                “{@now_playing.body}”
              </p>
              <p class="mt-1 text-xs font-semibold opacity-65">{@now_playing.nickname}</p>
            <% else %>
              <p class="mt-1 truncate text-sm font-bold sm:text-base">#{@channel.name}</p>
            <% end %>
          </div>

          <div class="flex flex-col items-end gap-2">
            <button
              id="drawer-toggle"
              type="button"
              phx-click="toggle_drawer"
              aria-controls="channel-drawer"
              aria-expanded={to_string(@drawer_open?)}
              class="pointer-events-auto rounded-full border-2 border-black bg-[#ead9eb]/90 px-4 py-2 text-xs font-black text-black shadow-[3px_3px_0_#000] transition hover:-translate-y-0.5"
            >
              {if @drawer_open?, do: "× Chat", else: "Open chat"}
            </button>
            <div
              id="viewer-count"
              class="rounded-full border-2 border-black bg-[#c9f3d1]/90 px-3 py-1.5 text-xs font-black text-black shadow-[3px_3px_0_#000]"
            >
              <.icon name="hero-eye" class="mr-1 inline size-4" /> {@participant_count}
            </div>
          </div>
        </header>

        <section
          id="channel-intro"
          data-intro-visible="true"
          class={[
            "channel-stage-intro",
            "pointer-events-none absolute inset-0 z-10 grid place-items-center px-6 text-center transition duration-300 lg:pr-[25rem]",
            @drawer_open? || "lg:pr-6"
          ]}
        >
          <div class="max-w-3xl text-white drop-shadow-[0_4px_0_rgba(0,0,0,1)]">
            <p class="text-xs font-black uppercase tracking-[0.35em] text-[#f2d7f4]">
              SlopDimension presents
            </p>
            <h1 class="mt-3 font-serif text-5xl font-black italic leading-none sm:text-7xl lg:text-8xl">
              {@channel.name}
            </h1>
            <div :if={@media_enabled} class="pointer-events-auto mx-auto mt-5 flex w-fit gap-2">
              <button
                id="player-toggle"
                type="button"
                phx-click={JS.dispatch("channel:toggle-playback", to: "#channel-media-player")}
                aria-label="Pause live video"
                data-player-state="playing"
                class="group grid size-14 place-items-center rounded-full border-2 border-white/80 bg-black/35 text-white shadow-[0_3px_0_#000] backdrop-blur transition hover:scale-105"
              >
                <.icon name="hero-pause-solid" class="size-6 group-data-[player-state=paused]:hidden" />
                <.icon
                  name="hero-play-solid"
                  class="hidden size-6 group-data-[player-state=paused]:block"
                />
              </button>
              <button
                id="player-mute-toggle"
                type="button"
                phx-click={JS.dispatch("channel:toggle-mute", to: "#channel-media-player")}
                aria-label="Unmute live video"
                data-muted="true"
                class="group grid size-11 place-items-center self-center rounded-full border-2 border-white/80 bg-black/35 text-white shadow-[0_3px_0_#000] backdrop-blur transition hover:scale-105"
              >
                <.icon
                  name="hero-speaker-x-mark-solid"
                  class="size-5 group-data-[muted=false]:hidden"
                />
                <.icon
                  name="hero-speaker-wave-solid"
                  class="hidden size-5 group-data-[muted=false]:block"
                />
              </button>
              <button
                id="player-fullscreen-toggle"
                type="button"
                phx-click={JS.dispatch("channel:toggle-fullscreen", to: "#channel-media-player")}
                aria-label="Enter fullscreen"
                data-fullscreen="false"
                class="group grid size-11 place-items-center self-center rounded-full border-2 border-white/80 bg-black/35 text-white shadow-[0_3px_0_#000] backdrop-blur transition hover:scale-105"
              >
                <.icon
                  name="hero-arrows-pointing-out-solid"
                  class="size-5 group-data-[fullscreen=true]:hidden"
                />
                <.icon
                  name="hero-arrows-pointing-in-solid"
                  class="hidden size-5 group-data-[fullscreen=true]:block"
                />
              </button>
            </div>
            <p class="mx-auto mt-5 max-w-xl text-sm font-semibold leading-6 text-white/90 sm:text-base">
              {@channel.topic || "An open conversation, broadcasting continuously."}
            </p>
          </div>
        </section>

        <nav
          id="channel-surf-remote"
          aria-label="Channel remote"
          class="absolute left-3 top-1/2 z-40 flex -translate-y-1/2 flex-col items-center rounded-[1.6rem] border-2 border-black bg-[#ead9eb]/95 p-2 text-black shadow-[4px_5px_0_#000] backdrop-blur-md sm:left-5"
        >
          <span class="mb-1 text-[8px] font-black uppercase tracking-[0.22em] opacity-55">Surf</span>
          <%= if @channel_count > 1 do %>
            <.link
              id="channel-previous"
              navigate={~p"/channels/#{@previous_channel.slug}"}
              aria-label={"Previous channel: #{@previous_channel.name}"}
              class="grid size-10 place-items-center rounded-full border-2 border-black bg-[#f6dfad] shadow-[2px_2px_0_#000] transition hover:-translate-y-0.5 hover:bg-[#ffe9ad] active:translate-y-0 active:shadow-none"
            >
              <.icon name="hero-chevron-up-solid" class="size-5" />
            </.link>
          <% else %>
            <button
              id="channel-previous"
              type="button"
              disabled
              class="grid size-10 place-items-center rounded-full border-2 border-black bg-black/10 opacity-35"
            >
              <.icon name="hero-chevron-up-solid" class="size-5" />
            </button>
          <% end %>
          <button
            id="channel-guide-toggle"
            type="button"
            phx-click={
              JS.remove_class("hidden", to: "#channel-surf-guide")
              |> JS.set_attribute({"aria-hidden", "false"}, to: "#channel-surf-guide")
              |> JS.set_attribute({"aria-expanded", "true"}, to: "#channel-guide-toggle")
            }
            aria-controls="channel-surf-guide"
            aria-expanded="false"
            class="my-2 grid size-12 place-items-center rounded-full border-2 border-black bg-[#c9f3d1] shadow-[2px_2px_0_#000] transition hover:rotate-3 hover:scale-105 active:shadow-none"
          >
            <span class="text-center text-[9px] font-black uppercase leading-none">
              CH<br /><span class="text-sm">{@channel_number || "—"}</span>
            </span>
          </button>
          <%= if @channel_count > 1 do %>
            <.link
              id="channel-next"
              navigate={~p"/channels/#{@next_channel.slug}"}
              aria-label={"Next channel: #{@next_channel.name}"}
              class="grid size-10 place-items-center rounded-full border-2 border-black bg-[#f3c5d7] shadow-[2px_2px_0_#000] transition hover:translate-y-0.5 hover:bg-[#ffcddd] active:translate-y-0 active:shadow-none"
            >
              <.icon name="hero-chevron-down-solid" class="size-5" />
            </.link>
          <% else %>
            <button
              id="channel-next"
              type="button"
              disabled
              class="grid size-10 place-items-center rounded-full border-2 border-black bg-black/10 opacity-35"
            >
              <.icon name="hero-chevron-down-solid" class="size-5" />
            </button>
          <% end %>
        </nav>

        <section
          id="channel-surf-guide"
          aria-hidden="true"
          class="absolute inset-0 z-50 hidden grid place-items-center bg-black/65 p-4 backdrop-blur-sm"
        >
          <div class="w-full max-w-2xl overflow-hidden rounded-[2rem] border-2 border-black bg-[#ead9eb] text-[#17131d] shadow-[7px_8px_0_#000]">
            <header class="flex items-center justify-between gap-4 border-b-2 border-black bg-[#bba2c2] px-5 py-4">
              <div>
                <p class="text-[10px] font-black uppercase tracking-[0.25em] opacity-60">
                  Live frequencies
                </p>
                <h2 class="font-serif text-3xl font-black italic">Where to next?</h2>
              </div>
              <button
                id="channel-guide-close"
                type="button"
                phx-click={
                  JS.add_class("hidden", to: "#channel-surf-guide")
                  |> JS.set_attribute({"aria-hidden", "true"}, to: "#channel-surf-guide")
                  |> JS.set_attribute({"aria-expanded", "false"}, to: "#channel-guide-toggle")
                }
                aria-label="Close channel guide"
                class="grid size-10 place-items-center rounded-full border-2 border-black bg-white/60 shadow-[2px_2px_0_#000] transition hover:rotate-6 hover:bg-white"
              >
                <.icon name="hero-x-mark" class="size-6" />
              </button>
            </header>
            <div
              id="channel-guide-list"
              phx-update="stream"
              class="max-h-[58dvh] space-y-2 overflow-y-auto p-4"
            >
              <.link
                :for={{id, channel} <- @streams.channel_guide}
                id={id}
                navigate={~p"/channels/#{channel.slug}"}
                aria-current={if(channel.id == @channel.id, do: "page", else: nil)}
                class={[
                  "group flex items-center gap-3 rounded-2xl border-2 border-black p-3 shadow-[3px_3px_0_#000] transition hover:-translate-y-0.5 hover:shadow-[4px_5px_0_#000]",
                  if(channel.id == @channel.id, do: "bg-[#c9f3d1]", else: "bg-[#f8edda]")
                ]}
              >
                <span class="grid size-10 shrink-0 place-items-center rounded-full border-2 border-black bg-black text-xs font-black text-white">
                  {Map.fetch!(@channel_numbers, channel.id)}
                </span>
                <span class="min-w-0 flex-1">
                  <strong class="block truncate text-base font-black">{channel.name}</strong>
                  <span class="block truncate text-xs font-semibold opacity-55">{channel.topic ||
                    "Always on"}</span>
                </span>
                <span class="shrink-0 text-[10px] font-black uppercase tracking-wider opacity-55">
                  {participant_count(channel)} watching
                </span>
                <.icon name="hero-arrow-right" class="size-5 transition group-hover:translate-x-1" />
              </.link>
            </div>
            <footer class="flex flex-wrap items-center justify-between gap-3 border-t-2 border-black bg-[#f3c5d7] px-5 py-3 text-xs font-bold">
              <span>Pick one. You’ll land directly in its room.</span>
              <div class="flex items-center gap-4">
                <.link
                  id="channel-account-link"
                  navigate={if @current_scope.user, do: ~p"/channels/new", else: ~p"/account"}
                  class="shrink-0 underline decoration-2 underline-offset-2 hover:no-underline"
                >
                  {if @current_scope.user, do: "Open a channel", else: "Claim your identity"}
                </.link>
                <.link
                  id="open-television"
                  navigate={~p"/?#{[channel: @channel.slug]}"}
                  class="shrink-0 underline decoration-2 underline-offset-2 hover:no-underline"
                >
                  Open television
                </.link>
              </div>
            </footer>
          </div>
        </section>

        <details class="absolute bottom-3 left-3 z-20 max-w-[calc(100vw-1.5rem)] sm:bottom-5 sm:left-5">
          <summary class="cursor-pointer list-none rounded-full border-2 border-black bg-[#f0d6a6]/90 px-3 py-1.5 text-[10px] font-black uppercase tracking-wider text-black shadow-[3px_3px_0_#000]">
            Stream info
          </summary>
          <div class="mt-2 w-[min(30rem,calc(100vw-1.5rem))] rounded-xl border-2 border-black bg-[#f8edda]/95 p-3 text-black shadow-[4px_4px_0_#000]">
            <label for="rtsp-url" class="text-[10px] font-black uppercase tracking-wider">RTSP URL</label>
            <input
              id="rtsp-url"
              readonly
              value={@rtsp_url}
              class="mt-1 w-full rounded-lg border-2 border-black bg-white px-3 py-2 font-mono text-xs"
            />
          </div>
        </details>

        <aside
          id="channel-drawer"
          aria-label="Channel conversation"
          class={[
            "absolute inset-x-0 bottom-0 z-30 flex h-[52dvh] flex-col border-t-2 border-black bg-[#d8c6dc]/92 text-[#17131d] shadow-[0_-5px_0_rgba(0,0,0,.85)] backdrop-blur-xl transition-transform duration-300 lg:inset-y-0 lg:left-auto lg:right-0 lg:h-full lg:w-96 lg:border-l-2 lg:border-t-0 lg:shadow-[-5px_0_0_rgba(0,0,0,.85)]",
            !@drawer_open? && "translate-y-[calc(100%-3rem)] lg:translate-x-full lg:translate-y-0"
          ]}
        >
          <nav
            class="grid h-12 shrink-0 grid-cols-2 border-b-2 border-black bg-[#bba2c2]"
            aria-label="Channel panels"
          >
            <button
              id="chat-tab"
              type="button"
              phx-click="select_panel"
              phx-value-panel="chat"
              aria-selected={to_string(@active_panel == :chat)}
              class={[
                "border-r border-black text-xs font-black uppercase tracking-[0.18em] transition hover:bg-white/25",
                @active_panel == :chat && "bg-[#f1e7f2]"
              ]}
            >Chat</button>
            <button
              id="queue-tab"
              type="button"
              phx-click="select_panel"
              phx-value-panel="queue"
              aria-selected={to_string(@active_panel == :queue)}
              class={[
                "border-l border-black text-xs font-black uppercase tracking-[0.18em] transition hover:bg-white/25",
                @active_panel == :queue && "bg-[#f1e7f2]"
              ]}
            >Queue <span class="ml-1 opacity-60">{@queue_count}</span></button>
          </nav>

          <div
            :if={@active_panel == :chat}
            id="chat-scroll"
            phx-hook="ChatScroll"
            class="min-h-0 flex-1 overflow-y-auto p-3 sm:p-4"
          >
            <div id="messages" phx-update="stream" class="space-y-3">
              <div
                id="messages-empty"
                class="hidden py-16 text-center text-sm font-bold opacity-55 only:block"
              >
                The room is quiet. Say the first thing.
              </div>
              <article
                :for={{id, message} <- @streams.messages}
                id={id}
                class={[
                  "rounded-2xl border-2 border-black px-4 py-3 shadow-[3px_3px_0_#000] transition hover:-translate-y-0.5",
                  message_card_class(message.visitor_id)
                ]}
              >
                <%= if message.deleted_at do %>
                  <p class="text-sm font-semibold italic opacity-55">
                    Message removed by a moderator.
                  </p>
                <% else %>
                  <div class="flex items-baseline justify-between gap-3">
                    <strong class="truncate text-sm font-black">{message.nickname}</strong>
                    <time class="shrink-0 text-[10px] font-bold opacity-45">{Calendar.strftime(
                      message.inserted_at,
                      "%H:%M"
                    )}</time>
                  </div>
                  <p class="mt-1 whitespace-pre-wrap break-words text-sm font-medium leading-5">
                    {message.body}
                  </p>
                  <.link
                    :if={feed_source_url(message)}
                    id={"feed-source-#{message.id}"}
                    href={feed_source_url(message)}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="mt-2 inline-flex text-xs font-black underline decoration-2 underline-offset-2"
                  >Read the original source</.link>
                <% end %>
              </article>
            </div>
          </div>

          <div
            :if={@active_panel == :queue}
            id="queue-scroll"
            class="min-h-0 flex-1 overflow-y-auto p-3 sm:p-4"
          >
            <div id="playback-queue" phx-update="stream" class="space-y-3">
              <div
                id="queue-empty"
                class="hidden py-16 text-center text-sm font-bold opacity-55 only:block"
              >
                Nothing waiting. History will keep the stream alive.
              </div>
              <article
                :for={{id, item} <- @streams.queue}
                id={id}
                class="rounded-2xl border-2 border-black bg-[#f6ebcc] px-4 py-3 shadow-[3px_3px_0_#000]"
              >
                <div class="flex items-center justify-between gap-3">
                  <strong class="truncate text-sm font-black">{item.nickname}</strong>
                  <span class="rounded-full border border-black/50 px-2 py-0.5 text-[9px] font-black uppercase tracking-wider">
                    {queue_status(item.status)}
                  </span>
                </div>
                <p class="mt-1 line-clamp-3 text-sm font-medium leading-5">{item.body}</p>
              </article>
            </div>
          </div>

          <div
            :if={@ban}
            id="banned-state"
            class="shrink-0 border-t-2 border-black bg-[#efb5bd] px-4 py-3 text-sm font-semibold"
          >
            <strong>Posting unavailable.</strong> Banned until {format_expiry(@ban.expires_at)}.
          </div>
          <div
            :if={@channel.archived_at}
            id="archived-state"
            class="shrink-0 border-t-2 border-black bg-[#f0d6a6] px-4 py-3 text-sm font-semibold"
          >
            <strong>Channel archived.</strong> History remains visible.
          </div>
          <div
            :if={@channel.posting_mode == "feed_only" and is_nil(@channel.archived_at)}
            id="feed-only-state"
            class="shrink-0 border-t-2 border-black bg-[#c9f3d1] px-4 py-3 text-sm font-semibold"
          >
            <strong>Automated feed.</strong>
            New {@channel.name} items are checked for family safety and turned into videos automatically.
          </div>

          <.form
            :if={is_nil(@ban) and is_nil(@channel.archived_at) and @channel.posting_mode == "chat"}
            for={@message_form}
            id="message-form"
            phx-change="validate"
            phx-submit="send"
            class="flex shrink-0 items-end gap-2 border-t-2 border-black bg-[#ead9eb] p-3"
          >
            <div class="min-w-0 flex-1">
              <.input
                field={@message_form[:body]}
                label={"Message as #{@visitor.nickname}"}
                maxlength="500"
                autocomplete="off"
                placeholder="Say something…"
                class="w-full rounded-xl border-2 border-black bg-white px-3 py-2 text-sm text-black outline-none transition focus:ring-4 focus:ring-fuchsia-300/60"
              />
            </div>
            <.button
              id="message-send"
              phx-disable-with="Checking…"
              class="mb-0.5 rounded-xl border-2 border-black bg-[#c9f3d1] px-4 py-2.5 text-sm font-black text-black shadow-[2px_2px_0_#000] transition hover:-translate-y-0.5"
            >Send</.button>
          </.form>
          <p
            :if={@pending_submission_count > 0}
            id="pending-moderation-status"
            class="shrink-0 border-t-2 border-black bg-[#f6dfad] px-4 py-2 text-xs font-bold text-black"
          >
            {@pending_submission_count} private safety check pending · not visible or on air
          </p>
        </aside>
      </div>
    </Layouts.app>
    """
  end

  defp format_expiry(nil), do: "further notice"
  defp format_expiry(datetime), do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M UTC")

  defp feed_source_url(%{feed_item: %SlopDimension.Feeds.Item{source_url: url}}), do: url
  defp feed_source_url(_message), do: nil

  defp participant_names(presence) do
    presence
    |> Map.values()
    |> Enum.map(fn %{metas: [meta | _]} -> meta.nickname end)
    |> Enum.sort()
  end

  defp message_card_class(visitor_id) do
    classes = ~w(bg-[#f3c5d7] bg-[#c9d8f3] bg-[#c9f3d1] bg-[#f6dfad] bg-[#dfc9f3])
    Enum.at(classes, :erlang.phash2(visitor_id, length(classes)))
  end

  defp participant_count(channel), do: Presence.list(Chat.room_topic(channel)) |> map_size()

  defp channel_numbers(channels) do
    channels
    |> Enum.with_index(1)
    |> Map.new(fn {channel, number} -> {channel.id, number} end)
  end

  defp queue_status("encoding"), do: "Encoding"
  defp queue_status("ready"), do: "Ready"
  defp queue_status("fallback_ready"), do: "Fallback"

  defp decrement_pending(socket),
    do: update(socket, :pending_submission_count, &max(&1 - 1, 0))

  defp moderation_message(category) do
    label =
      case category do
        "hate_or_harassment" -> "harassment or hateful content"
        "sexual_or_nudity" -> "sexual or nude content"
        "violence_or_threat" -> "violence or threats"
        "self_harm" -> "self-harm content"
        "illegal_or_drugs" -> "illegal activity or drug content"
        "personal_data" -> "personal information"
        "profanity_or_mature" -> "profanity or mature content"
        "spam_or_scam" -> "spam or scam content"
        _ -> "content that could not be confirmed as family safe"
      end

    "Your message was not published because it contains #{label}."
  end
end
