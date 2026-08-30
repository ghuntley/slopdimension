defmodule SlopDimensionWeb.ChannelIndexLive do
  use SlopDimensionWeb, :live_view

  alias SlopDimension.Chat
  alias SlopDimension.Chat.Channel
  alias SlopDimension.Media
  alias SlopDimensionWeb.LiveReactions
  alias SlopDimensionWeb.Presence

  @impl true
  def mount(params, session, socket) do
    visitor = visitor_from(session)
    channels = Chat.list_channels()
    selected_channel = resolve_channel(params["channel"])

    socket =
      socket
      |> assign(:page_title, "Live television")
      |> assign(:visitor, visitor)
      |> assign(:channel_count, length(channels))
      |> assign(:guide_open?, params["guide"] in ["1", "true"])
      |> assign(:media_enabled, Media.enabled?())
      |> assign(:selected_channel, nil)
      |> assign(:channel_number, nil)
      |> assign(:hls_path, nil)
      |> assign(:now_playing, nil)
      |> assign(:playback_kind, "idle")
      |> assign(:viewer_count, 0)
      |> assign(:reaction_counts, %{like: 0, dislike: 0})
      |> assign(:viewer_reaction, nil)
      |> assign(:tuning?, is_nil(selected_channel) and channels != [])
      |> stream(:channels, channels)

    socket =
      if connected?(socket) do
        Phoenix.PubSub.subscribe(SlopDimension.PubSub, "channels")
        Enum.each(channels, &Phoenix.PubSub.subscribe(SlopDimension.PubSub, Chat.room_topic(&1)))
        socket
      else
        socket
      end

    socket = select_channel(socket, selected_channel)

    socket =
      if is_nil(selected_channel) and channels != [],
        do: assign(socket, :tuning?, true),
        else: socket

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    selected_channel = resolve_channel(params["channel"])

    cond do
      selected_channel -> {:noreply, select_channel(socket, selected_channel)}
      is_binary(params["channel"]) -> tune_to(socket, List.first(Chat.list_channels()))
      true -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("resume_channel", %{"slug" => slug}, socket) do
    tune_to(socket, resolve_channel(slug) || List.first(Chat.list_channels()))
  end

  def handle_event("tune", %{"direction" => direction}, socket)
      when direction in ["next", "previous"] do
    channel =
      case socket.assigns.selected_channel do
        nil -> List.first(Chat.list_channels())
        selected -> Chat.next_public_channel(selected, String.to_existing_atom(direction))
      end

    tune_to(socket, channel)
  end

  def handle_event("select_channel", %{"slug" => slug}, socket) do
    case resolve_channel(slug) do
      nil -> {:noreply, socket}
      channel -> tune_to(assign(socket, :guide_open?, false), channel)
    end
  end

  def handle_event("toggle_guide", _params, socket) do
    {:noreply, assign(socket, :guide_open?, !socket.assigns.guide_open?)}
  end

  def handle_event("react", params, socket) do
    case socket.assigns.selected_channel do
      nil -> {:reply, %{accepted: false}, socket}
      channel -> LiveReactions.react(socket, channel.id, socket.assigns.visitor, params)
    end
  end

  @impl true
  def handle_info({:channel_created, channel}, socket) do
    Phoenix.PubSub.subscribe(SlopDimension.PubSub, Chat.room_topic(channel))

    socket =
      socket
      |> assign(:channel_count, length(Chat.list_channels()))
      |> stream_insert(:channels, channel)

    if socket.assigns.selected_channel, do: {:noreply, socket}, else: tune_to(socket, channel)
  end

  def handle_info({:channel_state, %{archived_at: nil} = channel}, socket) do
    Phoenix.PubSub.subscribe(SlopDimension.PubSub, Chat.room_topic(channel))

    {:noreply,
     socket
     |> assign(:channel_count, length(Chat.list_channels()))
     |> stream_insert(:channels, channel)}
  end

  def handle_info({:channel_state, channel}, socket) do
    socket =
      socket
      |> assign(:channel_count, length(Chat.list_channels()))
      |> stream_delete(:channels, channel)

    if selected?(socket, channel.id) do
      socket
      |> assign(:tuning?, true)
      |> tune_to(Chat.next_public_channel(channel, :next))
    else
      {:noreply, socket}
    end
  end

  def handle_info({event, %SlopDimension.Chat.Message{}}, socket)
      when event in [:message_created, :message_deleted],
      do: {:noreply, socket}

  def handle_info({:playback_snapshot, channel_id, snapshot}, socket) do
    if selected?(socket, channel_id) do
      {:noreply,
       socket
       |> assign(:now_playing, snapshot.now_playing)
       |> assign(:playback_kind, snapshot.playback_kind)
       |> LiveReactions.hydrate(snapshot.now_playing, socket.assigns.visitor)}
    else
      {:noreply, socket}
    end
  end

  def handle_info(
        {:media_reaction_delta, channel_id, media_id, delta, voter_id, reaction},
        socket
      ) do
    if selected?(socket, channel_id) do
      {:noreply, LiveReactions.apply_delta(socket, media_id, delta, voter_id, reaction)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:media_reaction_burst, channel_id, media_id, reaction, pulses}, socket) do
    if selected?(socket, channel_id) do
      {:noreply, LiveReactions.push_burst(socket, media_id, reaction, pulses)}
    else
      {:noreply, socket}
    end
  end

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff", topic: "room:" <> id}, socket) do
    channel = Enum.find(Chat.list_channels(), &(to_string(&1.id) == id))
    socket = if channel, do: stream_insert(socket, :channels, channel), else: socket

    socket =
      if selected?(socket, id) do
        assign(socket, :viewer_count, participant_count(socket.assigns.selected_channel))
      else
        socket
      end

    {:noreply, socket}
  end

  defp tune_to(socket, nil), do: {:noreply, select_channel(socket, nil)}

  defp tune_to(socket, channel),
    do: {:noreply, push_patch(socket, to: ~p"/?#{[channel: channel.slug]}")}

  defp select_channel(socket, channel) do
    current = socket.assigns.selected_channel

    if same_channel?(current, channel) do
      refresh_selected(socket, channel)
    else
      socket
      |> leave_channel(current)
      |> join_channel(channel)
      |> refresh_selected(channel)
    end
  end

  defp refresh_selected(socket, nil) do
    socket
    |> assign(:selected_channel, nil)
    |> assign(:channel_number, nil)
    |> assign(:hls_path, nil)
    |> assign(:now_playing, nil)
    |> assign(:playback_kind, "idle")
    |> assign(:viewer_count, 0)
    |> assign(:tuning?, false)
    |> LiveReactions.hydrate(nil, socket.assigns.visitor)
  end

  defp refresh_selected(socket, channel) do
    playback = Media.playback_snapshot(channel.id)

    socket
    |> assign(:selected_channel, channel)
    |> assign(:channel_number, Chat.public_channel_number(channel))
    |> assign(:hls_path, player_path(channel))
    |> assign(:now_playing, playback.now_playing)
    |> assign(:playback_kind, playback.playback_kind)
    |> assign(:viewer_count, participant_count(channel))
    |> assign(:tuning?, false)
    |> LiveReactions.hydrate(playback.now_playing, socket.assigns.visitor)
  end

  defp join_channel(socket, nil), do: socket

  defp join_channel(socket, channel) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(SlopDimension.PubSub, Media.playback_topic(channel.id))

      {:ok, _} =
        Presence.track(self(), Chat.room_topic(channel), socket.assigns.visitor.id, %{
          nickname: socket.assigns.visitor.nickname,
          joined_at: System.system_time(:second),
          viewing_from: "television"
        })
    end

    socket
  end

  defp leave_channel(socket, nil), do: socket

  defp leave_channel(socket, channel) do
    if connected?(socket) do
      Presence.untrack(self(), Chat.room_topic(channel), socket.assigns.visitor.id)
      Phoenix.PubSub.unsubscribe(SlopDimension.PubSub, Media.playback_topic(channel.id))
    end

    socket
  end

  defp resolve_channel(slug) when is_binary(slug) and slug != "",
    do: Chat.get_public_channel_by_slug(slug)

  defp resolve_channel(_slug), do: nil

  defp player_path(channel) do
    channel
    |> Media.hls_path()
    |> String.replace_suffix("/index.m3u8", "/")
    |> Kernel.<>(
      "?controls=false&muted=true&autoplay=true&playsinline=true&disablepictureinpicture=true"
    )
  end

  defp webrtc_player_path(channel) do
    "/media/webrtc/channels/#{channel.slug}/?controls=false&muted=true&autoplay=true&playsinline=true&disablepictureinpicture=true"
  end

  defp same_channel?(nil, nil), do: true
  defp same_channel?(%Channel{id: id}, %Channel{id: id}), do: true
  defp same_channel?(_current, _channel), do: false

  defp selected?(socket, channel_id) do
    case socket.assigns.selected_channel do
      %Channel{id: id} -> to_string(id) == to_string(channel_id)
      nil -> false
    end
  end

  defp visitor_from(session) do
    %{id: session["visitor_id"], nickname: session["nickname"], ip_hash: session["ip_hash"]}
  end

  def participant_count(channel), do: Presence.list(Chat.room_topic(channel)) |> map_size()

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} variant={:immersive}>
      <div
        id="television-home"
        phx-hook="TVTuner"
        data-channel-slug={@selected_channel && @selected_channel.slug}
        class="relative h-dvh overflow-hidden bg-[#17131d] text-[#17131d]"
      >
        <div class="absolute inset-0 bg-[radial-gradient(circle_at_50%_25%,#5b465f_0%,#28202c_42%,#100d13_100%)]">
        </div>
        <div class="absolute inset-x-0 bottom-0 h-[22%] bg-[#241b22] [clip-path:polygon(0_45%,100%_0,100%_100%,0_100%)]">
        </div>

        <main class="relative z-10 mx-auto grid h-full max-w-[94rem] grid-rows-[minmax(0,1fr)_auto] gap-3 p-3 sm:p-5 lg:grid-cols-[minmax(0,1fr)_17rem] lg:grid-rows-1 lg:gap-8 lg:p-8">
          <section
            class="flex min-h-0 items-center justify-center"
            aria-label="SlopDimension television"
          >
            <div class="relative w-full max-w-6xl rounded-[2.5rem] border-[5px] border-black bg-[#cab6a2] p-3 shadow-[10px_12px_0_#000,0_24px_70px_rgba(0,0,0,.5)] sm:p-5 lg:rounded-[3.5rem] lg:border-[7px] lg:p-7">
              <div class="absolute left-10 top-1 h-2 w-24 rounded-full bg-white/30"></div>
              <div
                id="home-tv-screen"
                class="relative aspect-video overflow-hidden rounded-[1.7rem] border-4 border-black bg-black shadow-[inset_0_0_45px_rgba(0,0,0,.9)] lg:rounded-[2.4rem] lg:border-[6px]"
              >
                <%= if @selected_channel && @media_enabled && !@tuning? do %>
                  <div
                    id={"home-tv-player-#{@selected_channel.id}"}
                    phx-hook="BroadcastPlayer"
                    phx-update="ignore"
                    data-play-control="#tv-play-toggle"
                    data-mute-control="#tv-mute-toggle"
                    data-fullscreen-control="#tv-fullscreen-toggle"
                    data-fullscreen-target="#home-tv-screen"
                    class="absolute inset-0"
                  >
                    <iframe
                      data-transport="hls"
                      src={@hls_path}
                      title={"HLS fallback for #{@selected_channel.name}"}
                      class="absolute inset-0 size-full border-0 bg-black opacity-0 transition-opacity duration-150"
                      allow="autoplay; fullscreen"
                      allowfullscreen
                    ></iframe>
                    <iframe
                      data-transport="webrtc"
                      src={webrtc_player_path(@selected_channel)}
                      title={"WebRTC live channel #{@selected_channel.name}"}
                      class="absolute inset-0 size-full border-0 bg-black transition-opacity duration-150"
                      allow="autoplay; fullscreen"
                      allowfullscreen
                    ></iframe>
                  </div>
                <% else %>
                  <div
                    id="tv-no-signal"
                    class="tv-static absolute inset-0 grid place-items-center bg-[#111] text-center text-white"
                  >
                    <div class="relative z-10 rounded-xl border-2 border-white/80 bg-black/70 px-6 py-4 font-mono shadow-[4px_4px_0_#000]">
                      <p class="text-xl font-black uppercase tracking-[0.3em]">
                        {if @tuning?, do: "Tuning", else: "No signal"}
                      </p>
                      <p class="mt-2 text-xs text-white/65">
                        {if @channel_count == 0,
                          do: "Open the guide to create the first channel.",
                          else: "Finding your last channel…"}
                      </p>
                    </div>
                  </div>
                <% end %>

                <div class="tv-scanlines pointer-events-none absolute inset-0 z-10"></div>
                <div class="pointer-events-none absolute inset-0 z-10 rounded-[inherit] shadow-[inset_0_0_80px_rgba(0,0,0,.65)]">
                </div>

                <.media_reactions
                  id="home"
                  available={!is_nil(@selected_channel)}
                  now_playing={@now_playing}
                  counts={@reaction_counts}
                  viewer_reaction={@viewer_reaction}
                  controls_class="bottom-20 left-1/2 -translate-x-1/2 sm:bottom-24"
                />

                <div
                  :if={@selected_channel}
                  class="pointer-events-none absolute inset-x-0 top-0 z-20 flex items-start justify-between gap-3 p-3 sm:p-5"
                >
                  <div
                    id="tv-channel-display"
                    class="rounded-xl border-2 border-white/80 bg-black/65 px-3 py-2 font-mono text-white shadow-[3px_3px_0_#000] backdrop-blur"
                  >
                    <p class="text-[10px] uppercase tracking-[0.25em] text-white/60">Channel</p>
                    <p class="text-xl font-black leading-none">{channel_label(@channel_number)}</p>
                  </div>
                  <div
                    id="tv-viewer-count"
                    class="rounded-full border-2 border-white/80 bg-black/65 px-3 py-1.5 text-xs font-bold text-white shadow-[3px_3px_0_#000] backdrop-blur"
                  >
                    <.icon name="hero-eye" class="mr-1 inline size-4" /> {@viewer_count}
                  </div>
                </div>

                <div
                  :if={@selected_channel}
                  class="pointer-events-none absolute inset-x-0 bottom-0 z-20 bg-gradient-to-t from-black/90 via-black/45 to-transparent px-4 pb-4 pt-16 text-white sm:px-6 sm:pb-6"
                >
                  <p class="text-[10px] font-black uppercase tracking-[0.3em] text-[#edc8ef]">
                    {if @now_playing, do: "Now playing #{@playback_kind}", else: "Live now"}
                  </p>
                  <p
                    :if={@now_playing && @now_playing.render_kind == "ai_visualization"}
                    id="home-ai-visualization-badge"
                    class="mt-1 text-[9px] font-black uppercase tracking-[0.2em] text-cyan-200"
                  >
                    AI-generated visualization
                  </p>
                  <h1 class="mt-1 truncate font-serif text-2xl font-black italic drop-shadow-[0_2px_0_#000] sm:text-4xl">
                    {@selected_channel.name}
                  </h1>
                  <p class="mt-1 line-clamp-1 text-xs font-semibold text-white/75 sm:text-sm">
                    {if @now_playing,
                      do: @now_playing.body,
                      else: @selected_channel.topic || "An open conversation."}
                  </p>
                </div>
              </div>

              <div class="mt-3 flex items-center justify-between px-2 sm:mt-4 sm:px-4">
                <div>
                  <p class="font-black uppercase tracking-[0.22em]">SlopDimension</p>
                  <p class="text-[9px] font-bold uppercase tracking-wider opacity-50">
                    Infinite public access television
                  </p>
                </div>
                <div class="flex gap-2">
                  <span class="size-2 rounded-full border border-black bg-emerald-400 shadow-[0_0_8px_#34d399]"></span><span class="size-2 rounded-full border border-black bg-[#6b596a]"></span>
                </div>
              </div>
            </div>
          </section>

          <aside
            id="tv-remote"
            class="mx-auto flex w-full max-w-2xl items-center gap-3 rounded-[2rem] border-4 border-black bg-[#29232e] p-3 text-white shadow-[7px_8px_0_#000] lg:my-auto lg:w-64 lg:flex-col lg:gap-4 lg:rounded-[3rem] lg:border-[5px] lg:p-5"
          >
            <div class="hidden text-center lg:block">
              <p class="text-[10px] font-black uppercase tracking-[0.28em] text-white/45">
                Slop remote
              </p>
              <div class="mt-2 rounded-lg border-2 border-black bg-[#9bad8f] px-6 py-2 font-mono text-lg font-black text-[#182015] shadow-[inset_0_0_10px_rgba(0,0,0,.25)]">
                {channel_label(@channel_number)}
              </div>
            </div>

            <button
              id="tv-guide-button"
              type="button"
              phx-click="toggle_guide"
              class="remote-button bg-[#f0d6a6] text-black"
            ><.icon name="hero-list-bullet" class="size-5" /><span>Guide</span></button>

            <div class="grid grid-cols-2 gap-2 lg:w-full lg:grid-cols-1">
              <button
                id="channel-up"
                type="button"
                phx-click="tune"
                phx-value-direction="next"
                disabled={is_nil(@selected_channel)}
                class="remote-button bg-[#d8c6dc] text-black disabled:opacity-35"
              ><.icon name="hero-chevron-up" class="size-5" /><span>CH+</span></button>
              <button
                id="channel-down"
                type="button"
                phx-click="tune"
                phx-value-direction="previous"
                disabled={is_nil(@selected_channel)}
                class="remote-button bg-[#d8c6dc] text-black disabled:opacity-35"
              ><.icon name="hero-chevron-down" class="size-5" /><span>CH−</span></button>
            </div>

            <div class="grid grid-cols-4 gap-2 lg:w-full">
              <button
                id="tv-play-toggle"
                type="button"
                phx-click={
                  JS.dispatch("channel:toggle-playback", to: "iframe[phx-hook=BroadcastPlayer]")
                }
                disabled={is_nil(@selected_channel)}
                data-player-state="playing"
                aria-label="Pause television"
                class="remote-icon-button group disabled:opacity-35"
              ><.icon name="hero-pause-solid" class="size-5 group-data-[player-state=paused]:hidden" /><.icon
                name="hero-play-solid"
                class="hidden size-5 group-data-[player-state=paused]:block"
              /></button>
              <button
                id="tv-mute-toggle"
                type="button"
                phx-click={JS.dispatch("channel:toggle-mute", to: "iframe[phx-hook=BroadcastPlayer]")}
                disabled={is_nil(@selected_channel)}
                data-muted="true"
                aria-label="Unmute television"
                class="remote-icon-button group disabled:opacity-35"
              ><.icon name="hero-speaker-x-mark-solid" class="size-5 group-data-[muted=false]:hidden" /><.icon
                name="hero-speaker-wave-solid"
                class="hidden size-5 group-data-[muted=false]:block"
              /></button>
              <button
                id="tv-fullscreen-toggle"
                type="button"
                phx-click={
                  JS.dispatch("channel:toggle-fullscreen", to: "iframe[phx-hook=BroadcastPlayer]")
                }
                disabled={is_nil(@selected_channel)}
                data-fullscreen="false"
                aria-label="Enter fullscreen"
                class="remote-icon-button group disabled:opacity-35"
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
              <.link
                id="tv-chat-button"
                navigate={
                  if @selected_channel, do: ~p"/channels/#{@selected_channel.slug}", else: ~p"/"
                }
                aria-disabled={to_string(is_nil(@selected_channel))}
                class={[
                  "remote-icon-button",
                  is_nil(@selected_channel) && "pointer-events-none opacity-35"
                ]}
              ><.icon name="hero-chat-bubble-left-right" class="size-5" /><span class="sr-only">Open channel chat</span></.link>
            </div>
          </aside>
        </main>

        <section
          id="tv-guide"
          aria-label="Channel guide"
          aria-hidden={to_string(!@guide_open?)}
          class={[
            "absolute inset-0 z-50 flex items-center justify-center bg-black/70 p-3 backdrop-blur-md transition duration-200 sm:p-6",
            if(@guide_open?, do: "opacity-100", else: "pointer-events-none opacity-0")
          ]}
        >
          <div class="grid max-h-[92dvh] w-full max-w-5xl overflow-hidden rounded-[2rem] border-4 border-black bg-[#d8c6dc] shadow-[10px_12px_0_#000] lg:grid-cols-[1.2fr_0.8fr]">
            <div class="flex min-h-0 flex-col border-b-2 border-black lg:border-b-0 lg:border-r-2">
              <header class="flex items-center justify-between border-b-2 border-black bg-[#bba2c2] px-5 py-4">
                <div>
                  <p class="text-[10px] font-black uppercase tracking-[0.28em] opacity-55">
                    Tonight on
                  </p><h2 class="font-serif text-3xl font-black italic">Channel Guide</h2>
                </div>
                <button
                  id="guide-close"
                  type="button"
                  phx-click="toggle_guide"
                  aria-label="Close channel guide"
                  class="grid size-10 place-items-center rounded-full border-2 border-black bg-[#f3c5d7] shadow-[2px_2px_0_#000] transition hover:-translate-y-0.5"
                ><.icon name="hero-x-mark" class="size-5" /></button>
              </header>
              <div
                id="channels"
                phx-update="stream"
                class="min-h-0 flex-1 space-y-3 overflow-y-auto p-4"
              >
                <div
                  id="channels-empty"
                  class="hidden rounded-2xl border-2 border-dashed border-black/50 p-10 text-center font-bold opacity-55 only:block"
                >
                  No channels are broadcasting yet.
                </div>
                <button
                  :for={{id, channel} <- @streams.channels}
                  id={id}
                  type="button"
                  phx-click="select_channel"
                  phx-value-slug={channel.slug}
                  class={[
                    "group flex w-full items-center gap-4 rounded-2xl border-2 border-black px-4 py-3 text-left shadow-[3px_3px_0_#000] transition hover:-translate-y-0.5",
                    if(@selected_channel && @selected_channel.id == channel.id,
                      do: "bg-[#c9f3d1]",
                      else: "bg-[#f6ebcc]"
                    )
                  ]}
                >
                  <span class="grid size-11 shrink-0 place-items-center rounded-xl border-2 border-black bg-black font-mono text-sm font-black text-white">{channel_label(
                    Chat.public_channel_number(channel)
                  )}</span>
                  <span class="min-w-0 flex-1"><strong class="block truncate text-base font-black">{channel.name}</strong><span class="block truncate text-xs font-semibold opacity-55">{channel.topic ||
                    "Open conversation"}</span></span>
                  <span class="shrink-0 text-xs font-black opacity-55">{participant_count(channel)} watching</span>
                </button>
              </div>
            </div>

            <aside class="min-h-0 overflow-y-auto bg-[#ead9eb] p-5 sm:p-6">
              <p class="text-[10px] font-black uppercase tracking-[0.28em] opacity-50">
                Broadcast your own
              </p>
              <h2 class="mt-1 text-2xl font-black">Open a channel</h2>
              <p class="mt-2 text-sm font-semibold opacity-60">
                You are tuning as {@visitor.nickname}.
              </p>
              <.link
                id="channel-create-link"
                navigate={if @current_scope.user, do: ~p"/channels/new", else: ~p"/account"}
                class="mt-5 flex w-full items-center justify-center gap-2 rounded-xl border-2 border-black bg-[#c9f3d1] px-4 py-3 font-black text-black shadow-[3px_3px_0_#000] transition hover:-translate-y-0.5"
              >
                <.icon
                  name={if @current_scope.user, do: "hero-video-camera", else: "hero-sparkles"}
                  class="size-5"
                />
                {if @current_scope.user,
                  do: "Open your channel",
                  else: "Claim your identity to broadcast"}
              </.link>
              <div class="mt-6 border-t-2 border-black/15 pt-5 text-sm font-semibold">
                <.link
                  href={~p"/profile"}
                  class="inline-flex items-center gap-2 underline decoration-2 underline-offset-4"
                ><.icon name="hero-user-circle" class="size-5" /> {if @current_scope.user,
                  do: "Account profile",
                  else: "Change anonymous nickname"}</.link>
              </div>
            </aside>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp channel_label(nil), do: "--"
  defp channel_label(number), do: number |> Integer.to_string() |> String.pad_leading(2, "0")
end
