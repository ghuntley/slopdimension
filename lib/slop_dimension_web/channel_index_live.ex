defmodule SlopDimensionWeb.ChannelIndexLive do
  use SlopDimensionWeb, :live_view

  alias SlopDimension.Chat
  alias SlopDimension.Chat.Channel
  alias SlopDimension.Moderation
  alias SlopDimensionWeb.Presence

  @impl true
  def mount(_params, session, socket) do
    visitor = visitor_from(session)
    channels = Chat.list_channels()

    socket =
      if connected?(socket) do
        Phoenix.PubSub.subscribe(SlopDimension.PubSub, "channels")
        Enum.each(channels, &Phoenix.PubSub.subscribe(SlopDimension.PubSub, Chat.room_topic(&1)))
        socket
      else
        socket
      end

    {:ok,
     socket
     |> assign(:current_scope, nil)
     |> assign(:visitor, visitor)
     |> assign(:channel_count, length(channels))
     |> assign(:channel_form, to_form(Chat.change_channel(%Channel{})))
     |> stream(:channels, channels)}
  end

  @impl true
  def handle_info({:channel_created, channel}, socket) do
    Phoenix.PubSub.subscribe(SlopDimension.PubSub, Chat.room_topic(channel))

    {:noreply,
     socket
     |> assign(:channel_count, length(Chat.list_channels()))
     |> stream_insert(:channels, channel)}
  end

  def handle_info({:channel_state, %{archived_at: nil} = channel}, socket) do
    Phoenix.PubSub.subscribe(SlopDimension.PubSub, Chat.room_topic(channel))

    {:noreply,
     socket
     |> assign(:channel_count, length(Chat.list_channels()))
     |> stream_insert(:channels, channel)}
  end

  def handle_info({:channel_state, channel}, socket),
    do:
      {:noreply,
       socket
       |> assign(:channel_count, length(Chat.list_channels()))
       |> stream_delete(:channels, channel)}

  # The directory listens to room topics for Presence updates. Message events on
  # those same topics do not change its channel cards.
  def handle_info({event, %SlopDimension.Chat.Message{}}, socket)
      when event in [:message_created, :message_deleted],
      do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff", topic: "room:" <> id}, socket) do
    case Enum.find(Chat.list_channels(), &(to_string(&1.id) == id)) do
      nil -> {:noreply, socket}
      channel -> {:noreply, stream_insert(socket, :channels, channel)}
    end
  end

  @impl true
  def handle_event("validate", %{"channel" => attrs}, socket) do
    form = %Channel{} |> Chat.change_channel(attrs) |> Map.put(:action, :validate) |> to_form()
    {:noreply, assign(socket, :channel_form, form)}
  end

  def handle_event("create", %{"channel" => attrs}, socket) do
    with :ok <- Moderation.allow_action(socket.assigns.visitor.id, :channel),
         nil <- Moderation.active_ban(socket.assigns.visitor.id, socket.assigns.visitor.ip_hash),
         {:ok, channel} <- Chat.create_channel(attrs) do
      {:noreply, push_navigate(socket, to: ~p"/channels/#{channel.slug}")}
    else
      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "Channel creation limit reached. Try again later.")}

      %SlopDimension.Moderation.Ban{} ->
        {:noreply, put_flash(socket, :error, "This anonymous identity is banned.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :channel_form, to_form(changeset))}
    end
  end

  defp visitor_from(session) do
    %{id: session["visitor_id"], nickname: session["nickname"], ip_hash: session["ip_hash"]}
  end

  def participant_count(channel), do: Presence.list(Chat.room_topic(channel)) |> map_size()

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <section class="grid gap-10 lg:grid-cols-[1.35fr_0.65fr]">
        <div>
          <p class="text-xs font-bold uppercase tracking-[0.32em] text-cyan-400">Open frequencies</p>
          <h1 class="mt-4 max-w-2xl text-5xl font-black tracking-tight text-white sm:text-6xl">
            Find the room where your people are talking.
          </h1>
          <p class="mt-5 max-w-xl text-lg leading-8 text-slate-400">
            Anonymous, topic-first conversation. No follower counts. No permanent profile. Just the room you are in now.
          </p>
          <div class="mt-8 flex items-center gap-3 text-sm text-slate-400">
            <span class="inline-flex size-2 rounded-full bg-emerald-400 shadow-[0_0_16px_#34d399]"></span>
            {@channel_count} live channels · chatting as
            <strong class="text-slate-200">{@visitor.nickname}</strong>
            <.link href={~p"/profile"} class="text-violet-300 hover:text-violet-200">change</.link>
          </div>
        </div>

        <aside class="rounded-3xl border border-slate-800 bg-slate-900/80 p-6 shadow-2xl">
          <h2 class="text-xl font-bold text-white">Start a channel</h2>
          <p class="mt-1 text-sm text-slate-400">Give a new conversation a name and a pulse.</p>
          <.form
            for={@channel_form}
            id="channel-create-form"
            phx-change="validate"
            phx-submit="create"
            class="mt-6 space-y-4"
          >
            <.input field={@channel_form[:name]} label="Channel name" maxlength="50" required />
            <.input field={@channel_form[:topic]} label="Topic" maxlength="160" />
            <.button
              phx-disable-with="Opening…"
              class="w-full rounded-xl bg-violet-400 px-4 py-3 font-bold text-slate-950 transition hover:bg-violet-300"
            >Open channel</.button>
          </.form>
        </aside>
      </section>

      <section class="mt-14">
        <div class="mb-5 flex items-end justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.25em] text-slate-500">Directory</p><h2 class="mt-2 text-2xl font-bold text-white">
              Choose a conversation
            </h2>
          </div>
        </div>
        <div id="channels" phx-update="stream" class="grid gap-4 md:grid-cols-2">
          <div
            id="channels-empty"
            class="hidden rounded-2xl border border-dashed border-slate-700 p-10 text-center text-slate-500 only:block"
          >
            No channels yet. Start the first one.
          </div>
          <.link
            :for={{id, channel} <- @streams.channels}
            id={id}
            navigate={~p"/channels/#{channel.slug}"}
            class="group rounded-2xl border border-slate-800 bg-slate-900/60 p-6 transition hover:-translate-y-1 hover:border-cyan-500/50 hover:bg-slate-900"
          >
            <div class="flex items-start justify-between gap-4">
              <h3 class="text-xl font-bold text-white group-hover:text-cyan-300">#{channel.name}</h3><span class="rounded-full bg-slate-800 px-3 py-1 text-xs text-slate-300">{participant_count(
                channel
              )} online</span>
            </div>
            <p class="mt-3 line-clamp-2 min-h-12 text-sm leading-6 text-slate-400">
              {channel.topic || "An open channel waiting for its first direction."}
            </p>
            <p class="mt-5 text-xs font-semibold uppercase tracking-wider text-cyan-400">
              Join the room →
            </p>
          </.link>
        </div>
      </section>
    </Layouts.app>
    """
  end
end
