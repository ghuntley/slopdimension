defmodule SlopDimensionWeb.ChannelLive do
  use SlopDimensionWeb, :live_view

  alias SlopDimension.Chat
  alias SlopDimension.Media
  alias SlopDimension.Moderation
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

    socket =
      socket
      |> assign(:current_scope, nil)
      |> assign(:channel, channel)
      |> assign(:visitor, visitor)
      |> assign(:ban, ban)
      |> assign(:participant_count, 0)
      |> assign(:participants, [])
      |> assign(:message_form, to_form(Chat.change_message()))
      |> assign(:media_enabled, Media.enabled?())
      |> assign(:rtsp_url, Media.public_rtsp_url(channel))
      |> assign(
        :hls_path,
        Media.hls_path(channel) |> String.replace_suffix("/index.m3u8", "/")
      )
      |> stream(:messages, messages)

    socket =
      if connected?(socket) and is_nil(ban) do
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
         :ok <- Moderation.allow_action(visitor.id, :message),
         {:ok, message} <-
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

      archived when not is_nil(archived) ->
        {:noreply, put_flash(socket, :error, "This channel is archived.")}

      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "You are sending too quickly. Pause for a moment.")}

      {:error, :archived} ->
        {:noreply, put_flash(socket, :error, "This channel is archived.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :message_form, to_form(changeset))}
    end
  end

  @impl true
  def handle_info({:message_created, message}, socket),
    do: {:noreply, stream_insert(socket, :messages, message)}

  def handle_info({:message_deleted, message}, socket),
    do: {:noreply, stream_insert(socket, :messages, message)}

  def handle_info({:channel_state, channel}, socket),
    do: {:noreply, assign(socket, :channel, channel)}

  def handle_info({:banned, ban}, socket), do: {:noreply, assign(socket, :ban, ban)}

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
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-5xl">
        <header class="flex flex-col gap-5 border-b border-slate-800 pb-6 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <.link
              navigate={~p"/"}
              class="text-xs font-bold uppercase tracking-[0.25em] text-cyan-400"
            >← Directory</.link><h1 class="mt-3 text-4xl font-black text-white">#{@channel.name}</h1><p class="mt-2 text-slate-400">
              {@channel.topic || "An open conversation."}
            </p>
          </div>
          <div class="rounded-full border border-slate-700 bg-slate-900 px-4 py-2 text-sm text-slate-300">
            <span class="mr-2 inline-block size-2 rounded-full bg-emerald-400"></span>{@participant_count} connected
          </div>
        </header>
        <section
          :if={@media_enabled}
          id="channel-media"
          class="mt-6 rounded-2xl border border-slate-800 bg-slate-950 p-4"
        >
          <iframe
            id="channel-media-player"
            src={@hls_path}
            title={"Live video feed for #{@channel.name}"}
            class="aspect-video w-full rounded-xl bg-black"
            allow="autoplay; fullscreen"
          ></iframe>
          <label
            for="rtsp-url"
            class="mt-3 block text-xs font-semibold uppercase tracking-wide text-slate-500"
          >RTSP URL</label>
          <input
            id="rtsp-url"
            readonly
            value={@rtsp_url}
            class="mt-1 w-full rounded-lg border border-slate-800 bg-slate-900 px-3 py-2 font-mono text-xs text-slate-300"
          />
        </section>
        <div id="participant-list" class="mt-4 flex flex-wrap gap-2">
          <span
            :for={name <- @participants}
            class="rounded-full bg-slate-900 px-3 py-1 text-xs text-slate-400"
          >{name}</span>
        </div>

        <div
          :if={@ban}
          id="banned-state"
          class="mt-8 rounded-2xl border border-rose-500/30 bg-rose-950/40 p-6 text-rose-200"
        >
          <strong>Posting unavailable.</strong>
          This anonymous identity is banned until {format_expiry(@ban.expires_at)}.
        </div>
        <div
          :if={@channel.archived_at}
          id="archived-state"
          class="mt-8 rounded-2xl border border-amber-500/30 bg-amber-950/40 p-6 text-amber-200"
        >
          <strong>Channel archived.</strong> History remains visible, but new messages are disabled.
        </div>

        <div
          id="chat-scroll"
          phx-hook="ChatScroll"
          class="mt-8 h-[55vh] overflow-y-auto rounded-3xl border border-slate-800 bg-slate-950/70 p-4 sm:p-6"
        >
          <div id="messages" phx-update="stream" class="space-y-3">
            <div id="messages-empty" class="hidden py-20 text-center text-slate-600 only:block">
              The room is quiet. Say the first thing.
            </div>
            <article
              :for={{id, message} <- @streams.messages}
              id={id}
              class="group rounded-2xl px-4 py-3 transition hover:bg-slate-900/70"
            >
              <%= if message.deleted_at do %>
                <p class="italic text-slate-600">Message removed by a moderator.</p>
              <% else %>
                <div class="flex items-baseline gap-3">
                  <strong class={["text-sm", nickname_class(message.visitor_id)]}>{message.nickname}</strong><time class="text-xs text-slate-600">{Calendar.strftime(
                    message.inserted_at,
                    "%H:%M"
                  )}</time>
                </div>
                <p class="mt-1 whitespace-pre-wrap break-words leading-7 text-slate-200">
                  {message.body}
                </p>
              <% end %>
            </article>
          </div>
        </div>

        <.form
          :if={is_nil(@ban) and is_nil(@channel.archived_at)}
          for={@message_form}
          id="message-form"
          phx-change="validate"
          phx-submit="send"
          class="mt-4 flex items-start gap-3"
        >
          <div class="flex-1">
            <.input
              field={@message_form[:body]}
              label={"Message as #{@visitor.nickname}"}
              maxlength="500"
              autocomplete="off"
            />
          </div>
          <.button
            phx-disable-with="Sending…"
            class="mt-8 rounded-xl bg-cyan-400 px-6 py-3 font-bold text-slate-950 transition hover:bg-cyan-300"
          >Send</.button>
        </.form>
      </div>
    </Layouts.app>
    """
  end

  defp format_expiry(nil), do: "further notice"
  defp format_expiry(datetime), do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M UTC")

  defp participant_names(presence) do
    presence
    |> Map.values()
    |> Enum.map(fn %{metas: [meta | _]} -> meta.nickname end)
    |> Enum.sort()
  end

  defp nickname_class(visitor_id) do
    classes = ~w(text-cyan-300 text-violet-300 text-emerald-300 text-amber-300 text-rose-300)
    Enum.at(classes, :erlang.phash2(visitor_id, length(classes)))
  end
end
