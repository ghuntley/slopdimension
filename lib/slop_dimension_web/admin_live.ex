defmodule SlopDimensionWeb.AdminLive do
  use SlopDimensionWeb, :live_view

  alias SlopDimension.{Accounts, Chat, Feeds, Media, Moderation}
  alias SlopDimensionWeb.Presence

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(SlopDimension.PubSub, "admin:moderation_inference")
    end

    {:ok, socket |> assign(:audit_filter, "") |> load()}
  end

  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("archive", %{"resource_id" => id, "reason" => reason}, socket) do
    channel = Chat.get_channel!(id)

    result =
      if channel.archived_at,
        do: Moderation.restore_channel(admin(socket), channel, reason),
        else: Moderation.archive_channel(admin(socket), channel, reason)

    {:noreply, result_flash(load(socket), result, "Channel status updated.")}
  end

  def handle_event("delete-message", %{"resource_id" => id, "reason" => reason}, socket) do
    result = Moderation.delete_message(admin(socket), Chat.get_message!(id), reason)
    {:noreply, result_flash(load(socket), result, "Message removed.")}
  end

  def handle_event(
        "edit-channel",
        %{"resource_id" => id, "reason" => reason, "channel" => attrs},
        socket
      ) do
    result = Moderation.update_channel(admin(socket), Chat.get_channel!(id), attrs, reason)
    {:noreply, result_flash(load(socket), result, "Channel updated.")}
  end

  def handle_event(
        "validate-channel",
        %{"resource_id" => id, "channel" => attrs},
        socket
      ) do
    channel_id = String.to_integer(id)
    forms = Map.put(socket.assigns.channel_forms, channel_id, to_form(attrs, as: :channel))
    {:noreply, assign(socket, :channel_forms, forms)}
  end

  def handle_event("ban", params, socket) do
    attrs = %{
      "visitor_id" => params["visitor_id"],
      "ip_hash" =>
        if(params["include_ip"] == "true", do: blank_to_nil(params["ip_hash"]), else: nil),
      "reason" => params["reason"],
      "expires_at" => params["expires_at"],
      "permanent" => params["permanent"]
    }

    result = Moderation.ban_visitor(admin(socket), attrs)

    case result do
      {:ok, ban} ->
        Phoenix.PubSub.broadcast(
          SlopDimension.PubSub,
          Chat.visitor_topic(ban.visitor_id),
          {:banned, ban}
        )

        {:noreply, load(socket) |> put_flash(:info, "Visitor banned.")}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, error_text(changeset))}
    end
  end

  def handle_event("revoke-ban", %{"id" => id}, socket) do
    ban = Enum.find(socket.assigns.bans, &(&1.id == String.to_integer(id)))
    result = Moderation.revoke_ban(admin(socket), ban, "Revoked from admin console")
    {:noreply, result_flash(load(socket), result, "Ban revoked.")}
  end

  def handle_event("update-ban", %{"resource_id" => id, "reason" => reason} = params, socket) do
    ban = Enum.find(socket.assigns.bans, &(&1.id == String.to_integer(id)))
    expires_at = if params["permanent"] == "true", do: nil, else: params["expires_at"]
    result = Moderation.update_ban(admin(socket), ban, %{"expires_at" => expires_at}, reason)
    {:noreply, result_flash(load(socket), result, "Ban updated.")}
  end

  def handle_event("filter-audit", %{"filter" => filter}, socket) do
    {:noreply, socket |> assign(:audit_filter, filter) |> load()}
  end

  def handle_event("create-admin", %{"admin" => attrs}, socket) do
    result = Accounts.create_admin(admin(socket), attrs)
    {:noreply, result_flash(load(socket), result, "Administrator created.")}
  end

  def handle_event("toggle-admin", %{"id" => id}, socket) do
    target = Accounts.get_admin!(id)
    result = Accounts.set_admin_enabled(admin(socket), target, !target.enabled)
    {:noreply, result_flash(load(socket), result, "Administrator status updated.")}
  end

  def handle_event("retry-media", %{"id" => id}, socket) do
    media = Enum.find(socket.assigns.media, &(&1.id == String.to_integer(id)))

    {:noreply,
     result_flash(
       load(socket),
       Moderation.retry_media(admin(socket), media),
       "Media encoding queued."
     )}
  end

  def handle_event("regenerate-media", %{"id" => id}, socket) do
    media = Enum.find(socket.assigns.media, &(&1.id == String.to_integer(id)))

    {:noreply,
     result_flash(
       load(socket),
       Moderation.regenerate_media(admin(socket), media),
       "Video regeneration queued with the latest prompt."
     )}
  end

  def handle_event("start-inference-login", %{"inference" => %{"model" => model}}, socket) do
    result = Moderation.start_inference_login(admin(socket), model)
    {:noreply, result_flash(load(socket), result, "Device login started.")}
  end

  def handle_event("cancel-inference-login", _params, socket) do
    result = Moderation.cancel_inference_login(admin(socket))
    {:noreply, result_flash(load(socket), result, "Device login cancelled.")}
  end

  def handle_event("change-inference-model", %{"inference" => %{"model" => model}}, socket) do
    result = Moderation.change_inference_model(admin(socket), model)
    {:noreply, result_flash(load(socket), result, "Inference model verified and updated.")}
  end

  def handle_event("disconnect-inference", _params, socket) do
    case Moderation.disconnect_inference(admin(socket)) do
      {:ok, :ok} ->
        {:noreply, load(socket) |> put_flash(:info, "Codex inference disconnected.")}

      {:ok, {:error, :revocation_failed}} ->
        {:noreply,
         load(socket)
         |> put_flash(
           :error,
           "Local credentials were erased, but remote revocation could not be confirmed."
         )}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_text(reason))}
    end
  end

  @impl true
  def handle_info({:moderation_inference_updated, _status}, socket) do
    {:noreply, load(socket)}
  end

  defp load(socket) do
    channels = Chat.list_all_channels()
    inference = Moderation.inference_status()

    socket
    |> assign(:stats, Chat.stats())
    |> assign(:connected_visitors, connected_visitors(channels))
    |> assign(:channels, channels)
    |> assign(
      :channel_forms,
      Map.new(channels, fn channel ->
        {channel.id,
         to_form(
           %{
             "name" => channel.name,
             "topic" => channel.topic || "",
             "video_prompt" => channel.video_prompt
           },
           as: :channel
         )}
      end)
    )
    |> assign(:channel_messages, Map.new(channels, &{&1.id, Chat.recent_messages(&1, 20)}))
    |> assign(:bans, Moderation.list_bans())
    |> assign(:admins, Accounts.list_admins())
    |> assign(
      :audit_events,
      Moderation.list_audit_events(100, Map.get(socket.assigns, :audit_filter, ""))
    )
    |> assign(:rate_activity, Moderation.rate_limit_activity())
    |> assign(:moderation_operations, Moderation.moderation_operations())
    |> assign(:moderation_decisions, Moderation.recent_moderation_decisions())
    |> assign(:inference, inference)
    |> assign(:inference_models, Moderation.inference_models())
    |> assign(:inference_form, to_form(%{"model" => inference.model}, as: :inference))
    |> assign(:media, Media.list_media())
    |> assign(:media_operations, Media.operations())
    |> assign(:feed_status, Feeds.status())
    |> assign(:admin_form, to_form(%{"email" => "", "password" => ""}, as: "admin"))
  end

  defp admin(socket), do: socket.assigns.current_scope.admin
  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value

  defp connected_visitors(channels) do
    channels
    |> Enum.flat_map(fn channel -> Presence.list(Chat.room_topic(channel)) |> Map.keys() end)
    |> MapSet.new()
    |> MapSet.size()
  end

  defp result_flash(socket, {:ok, _}, message), do: put_flash(socket, :info, message)
  defp result_flash(socket, :ok, message), do: put_flash(socket, :info, message)

  defp result_flash(socket, {:error, reason}, _message),
    do: put_flash(socket, :error, error_text(reason))

  defp error_text(%Ecto.Changeset{} = changeset),
    do: "Could not save: #{inspect(changeset.errors)}"

  defp error_text(reason), do: reason |> to_string() |> String.replace("_", " ")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-7xl">
        <header class="flex flex-col gap-5 border-b border-slate-800 pb-7 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <p class="text-xs font-bold uppercase tracking-[0.3em] text-rose-400">Operations</p><h1 class="mt-3 text-4xl font-black text-white">
              Control room
            </h1><p class="mt-2 text-slate-400">Signed in as {@current_scope.admin.email}</p>
          </div>
          <.link
            href={~p"/admin/logout"}
            method="delete"
            class="rounded-xl border border-slate-700 px-4 py-2 text-sm text-slate-300 hover:border-slate-500"
          >Log out</.link>
        </header>

        <nav class="mt-6 flex flex-wrap gap-2" aria-label="Administration">
          <.link
            :for={{label, path} <- admin_nav()}
            patch={path}
            class="rounded-full border border-slate-700 px-4 py-2 text-sm text-slate-300 transition hover:border-cyan-400 hover:text-white"
          >{label}</.link>
        </nav>

        <%= case @live_action do %>
          <% :index -> %>
            <.dashboard
              stats={@stats}
              connected={@connected_visitors}
              bans={@bans}
              activity={@rate_activity}
            />
          <% :channels -> %>
            <.channels_panel
              channels={@channels}
              messages={@channel_messages}
              channel_forms={@channel_forms}
            />
          <% :bans -> %>
            <.bans_panel bans={@bans} />
          <% :admins -> %>
            <.admins_panel admins={@admins} form={@admin_form} current_admin={@current_scope.admin} />
          <% :audit -> %>
            <.audit_panel events={@audit_events} filter={@audit_filter} />
          <% :media -> %>
            <.media_panel media={@media} operations={@media_operations} feed_status={@feed_status} />
          <% :moderation -> %>
            <.moderation_panel
              operations={@moderation_operations}
              decisions={@moderation_decisions}
              inference={@inference}
              inference_models={@inference_models}
              inference_form={@inference_form}
            />
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  attr :stats, :map, required: true
  attr :connected, :integer, required: true
  attr :bans, :list, required: true
  attr :activity, :map, required: true

  defp dashboard(assigns) do
    ~H"""
    <section id="admin-dashboard" class="mt-8 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
      <.metric label="Active channels" value={@stats.channels} /><.metric
        label="Connected visitors"
        value={@connected}
      /><.metric
        label="Messages · 24h"
        value={@stats.recent_messages}
      /><.metric
        label="Active bans"
        value={
          Enum.count(@bans, &SlopDimension.Moderation.Ban.active?(&1, DateTime.utc_now(:second)))
        }
      />
      <div class="sm:col-span-2 lg:col-span-4 rounded-2xl border border-slate-800 bg-slate-900 p-6">
        <h2 class="font-bold text-white">Recent throttle rejections</h2><p class="mt-2 text-sm text-slate-400">
          Ephemeral since the last application restart.
        </p><ul class="mt-4 space-y-2 text-sm text-slate-300">
          <li :for={item <- Enum.take(@activity.rejections, 10)}>
            {item.action} · {String.slice(item.visitor_id, 0, 8)} · {item.at}
          </li><li :if={@activity.rejections == []} class="text-slate-600">No recent rejections.</li>
        </ul>
      </div>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp metric(assigns) do
    ~H"""
    <div class="rounded-2xl border border-slate-800 bg-slate-900 p-6">
      <p class="text-sm text-slate-500">{@label}</p><p class="mt-2 text-4xl font-black text-white">
        {@value}
      </p>
    </div>
    """
  end

  attr :channels, :list, required: true
  attr :messages, :map, required: true
  attr :channel_forms, :map, required: true

  defp channels_panel(assigns) do
    ~H"""
    <section id="admin-channels" class="mt-8 space-y-6">
      <article
        :for={channel <- @channels}
        id={"admin-channel-#{channel.id}"}
        class="rounded-2xl border border-slate-800 bg-slate-900 p-6"
      >
        <div class="flex flex-wrap items-center justify-between gap-4">
          <div>
            <h2 class="text-xl font-bold text-white">#{channel.name}</h2><p class="text-sm text-slate-400">
              {channel.topic}
            </p>
            <p class="mt-1 text-xs text-fuchsia-300">
              Video creative direction · revision {channel.video_prompt_revision}
            </p>
          </div><.form
            for={to_form(%{}, as: :moderation)}
            id={"channel-state-#{channel.id}"}
            phx-submit="archive"
            class="flex gap-2"
          >
            <input type="hidden" name="resource_id" value={channel.id} /><input
              name="reason"
              required
              placeholder="Reason"
              class="rounded-lg border border-slate-700 bg-slate-950 px-3 text-sm"
            /><button class="rounded-lg bg-amber-400 px-4 py-2 text-sm font-bold text-slate-950">{if channel.archived_at,
              do: "Restore",
              else: "Archive"}</button>
          </.form>
        </div>
        <.channel_edit_form channel={channel} form={Map.fetch!(@channel_forms, channel.id)} />
        <div class="mt-5 space-y-2">
          <div
            :for={message <- Map.fetch!(@messages, channel.id)}
            class="rounded-xl bg-slate-950/70 p-4"
          >
            <%= if message.deleted_at do %>
              <p class="italic text-slate-600">Removed: {message.body}</p>
            <% else %>
              <p class="text-sm text-slate-200">
                <strong class="text-cyan-300">{message.nickname}</strong> {message.body}
              </p><div class="mt-3 flex flex-wrap gap-2">
                <.form
                  for={to_form(%{}, as: :moderation)}
                  id={"delete-message-#{message.id}"}
                  phx-submit="delete-message"
                  class="flex gap-2"
                >
                  <input type="hidden" name="resource_id" value={message.id} /><input
                    name="reason"
                    required
                    placeholder="Removal reason"
                    class="rounded-lg border border-slate-700 bg-slate-900 px-3 text-xs"
                  /><button class="text-xs font-semibold text-rose-300">Remove</button>
                </.form><.form
                  for={to_form(%{}, as: :ban)}
                  id={"ban-message-#{message.id}"}
                  phx-submit="ban"
                  class="flex gap-2"
                >
                  <input type="hidden" name="visitor_id" value={message.visitor_id} /><input
                    type="hidden"
                    name="ip_hash"
                    value={message.ip_hash}
                  /><input
                    name="reason"
                    required
                    placeholder="Ban reason"
                    class="rounded-lg border border-slate-700 bg-slate-900 px-3 text-xs"
                  /><label class="flex items-center gap-1 text-xs text-slate-400"><input
                    type="checkbox"
                    name="include_ip"
                    value="true"
                  />
                  Include IP hash</label><button class="text-xs font-semibold text-amber-300">Ban 24h</button>
                </.form>
              </div>
            <% end %>
          </div>
        </div>
      </article>
    </section>
    """
  end

  attr :channel, SlopDimension.Chat.Channel, required: true
  attr :form, Phoenix.HTML.Form, required: true

  defp channel_edit_form(assigns) do
    ~H"""
    <.form
      for={@form}
      id={"edit-channel-#{@channel.id}"}
      phx-change="validate-channel"
      phx-submit="edit-channel"
      class="mt-4 grid gap-3 sm:grid-cols-[1fr_2fr_1fr_auto]"
    >
      <input type="hidden" name="resource_id" value={@channel.id} />
      <.input
        field={@form[:name]}
        id={"channel-name-#{@channel.id}"}
        maxlength="50"
        required
        class="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm"
      />
      <div class="sm:col-span-4">
        <.input
          field={@form[:video_prompt]}
          type="textarea"
          id={"channel-video-prompt-#{@channel.id}"}
          label="Video creative direction"
          maxlength="2000"
          rows="5"
          required
          class="min-h-32 w-full resize-y rounded-xl border border-fuchsia-500/30 bg-slate-950 px-4 py-3 text-sm leading-6 text-slate-100 outline-none transition focus:border-fuchsia-400 focus:ring-2 focus:ring-fuchsia-500/20"
        />
        <p class="mt-1 text-xs text-slate-500">
          Shapes this channel's cast, palette, props, humor, and camera language. Global safety and eight-second structure remain enforced.
        </p>
      </div>
      <.input
        field={@form[:topic]}
        id={"channel-topic-#{@channel.id}"}
        maxlength="160"
        placeholder="Topic"
        class="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm"
      />
      <.input
        id={"channel-edit-reason-#{@channel.id}"}
        name="reason"
        value=""
        required
        placeholder="Edit reason"
        class="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm"
      />
      <button
        id={"save-channel-#{@channel.id}"}
        type="submit"
        class="rounded-lg border border-cyan-500/40 px-4 py-2 text-sm text-cyan-300"
      >Save</button>
    </.form>
    """
  end

  attr :bans, :list, required: true

  defp bans_panel(assigns) do
    ~H"""
    <section id="admin-bans" class="mt-8 space-y-3">
      <article
        :for={ban <- @bans}
        class="flex flex-wrap items-center justify-between gap-4 rounded-2xl border border-slate-800 bg-slate-900 p-5"
      >
        <div>
          <p class="font-mono text-sm text-white">{ban.visitor_id}</p><p class="mt-1 text-sm text-slate-400">
            {ban.reason} · until {ban.expires_at || "permanent"}
          </p>
        </div><div
          :if={SlopDimension.Moderation.Ban.active?(ban, DateTime.utc_now(:second))}
          class="flex flex-col gap-2"
        >
          <.form
            for={to_form(%{}, as: :ban_update)}
            id={"update-ban-#{ban.id}"}
            phx-submit="update-ban"
            class="flex flex-wrap gap-2"
          >
            <input type="hidden" name="resource_id" value={ban.id} /><input
              type="datetime-local"
              name="expires_at"
              class="rounded-lg border border-slate-700 bg-slate-950 px-2 text-xs"
            /><label class="flex items-center gap-1 text-xs text-slate-400"><input
              type="checkbox"
              name="permanent"
              value="true"
            />
            Permanent</label><input
              name="reason"
              required
              placeholder="Change reason"
              class="rounded-lg border border-slate-700 bg-slate-950 px-2 text-xs"
            /><button class="text-xs font-semibold text-cyan-300">Update</button>
          </.form><button
            phx-click="revoke-ban"
            phx-value-id={ban.id}
            class="self-end rounded-lg border border-rose-500/40 px-3 py-2 text-sm text-rose-300"
          >Revoke</button>
        </div>
      </article>
    </section>
    """
  end

  attr :admins, :list, required: true
  attr :form, :map, required: true
  attr :current_admin, :map, required: true

  defp admins_panel(assigns) do
    ~H"""
    <section id="admin-admins" class="mt-8 grid gap-6 lg:grid-cols-2">
      <div class="space-y-3">
        <article
          :for={admin <- @admins}
          class="flex items-center justify-between rounded-2xl border border-slate-800 bg-slate-900 p-5"
        >
          <div>
            <p class="font-semibold text-white">{admin.email}</p><p class="text-sm text-slate-500">
              {if admin.enabled, do: "Enabled", else: "Disabled"}
            </p>
          </div><button
            disabled={admin.id == @current_admin.id}
            phx-click="toggle-admin"
            phx-value-id={admin.id}
            class="text-sm text-cyan-300 disabled:text-slate-700"
          >{if admin.enabled, do: "Disable", else: "Enable"}</button>
        </article>
      </div><.form
        for={@form}
        id="create-admin-form"
        phx-submit="create-admin"
        class="h-fit space-y-4 rounded-2xl border border-slate-800 bg-slate-900 p-6"
      >
        <h2 class="text-xl font-bold text-white">Create administrator</h2><.input
          field={@form[:email]}
          type="email"
          label="Email"
          required
        /><.input
          field={@form[:password]}
          type="password"
          label="Temporary password"
          minlength="12"
          required
        /><.button class="w-full rounded-xl bg-cyan-400 px-4 py-3 font-bold text-slate-950">Create admin</.button>
      </.form>
    </section>
    """
  end

  attr :events, :list, required: true
  attr :filter, :string, required: true

  defp audit_panel(assigns) do
    ~H"""
    <section id="admin-audit" class="mt-8 overflow-hidden rounded-2xl border border-slate-800">
      <.form
        for={to_form(%{"filter" => @filter})}
        id="audit-filter-form"
        phx-change="filter-audit"
        class="border-b border-slate-800 bg-slate-900 p-4"
      >
        <input
          name="filter"
          value={@filter}
          placeholder="Filter by action, target, or reason"
          phx-debounce="300"
          class="w-full rounded-xl border border-slate-700 bg-slate-950 px-4 py-3 text-sm"
        />
      </.form>
      <table class="w-full text-left text-sm">
        <thead class="bg-slate-900 text-slate-400">
          <tr>
            <th class="p-4">Time</th><th class="p-4">Actor</th><th class="p-4">Action</th><th class="p-4">
              Target
            </th><th class="p-4">Reason</th>
          </tr>
        </thead><tbody class="divide-y divide-slate-800">
          <tr :for={event <- @events} class="bg-slate-950/60 text-slate-300">
            <td class="p-4">{event.inserted_at}</td><td class="p-4">{event.admin.email}</td><td class="p-4 font-mono text-cyan-300">
              {event.action}
            </td><td class="p-4">{event.target_type}:{event.target_id}</td><td class="p-4">
              {event.reason}
            </td>
          </tr>
        </tbody>
      </table>
    </section>
    """
  end

  defp admin_nav,
    do: [
      {"Overview", ~p"/admin"},
      {"Channels", ~p"/admin/channels"},
      {"Bans", ~p"/admin/bans"},
      {"Admins", ~p"/admin/admins"},
      {"Media", ~p"/admin/media"},
      {"AI moderation", ~p"/admin/moderation"},
      {"Audit", ~p"/admin/audit"}
    ]

  attr :operations, :map, required: true
  attr :decisions, :list, required: true
  attr :inference, :map, required: true
  attr :inference_models, :list, required: true
  attr :inference_form, Phoenix.HTML.Form, required: true

  defp moderation_panel(assigns) do
    ~H"""
    <section id="admin-moderation" class="mt-8 space-y-4">
      <article
        id="inference-configuration"
        class="overflow-hidden rounded-3xl border border-cyan-400/20 bg-[radial-gradient(circle_at_top_left,rgba(34,211,238,0.12),transparent_45%),linear-gradient(145deg,rgba(15,23,42,0.98),rgba(2,6,23,0.98))] shadow-2xl shadow-cyan-950/20"
      >
        <div class="grid gap-8 p-6 lg:grid-cols-[1.2fr_0.8fr] lg:p-8">
          <div>
            <div class="flex flex-wrap items-center gap-3">
              <span class="inline-flex size-10 items-center justify-center rounded-2xl bg-cyan-400/10 text-cyan-300 ring-1 ring-cyan-300/20">
                <.icon name="hero-bolt" class="size-5" />
              </span>
              <div>
                <p class="text-xs font-bold uppercase tracking-[0.24em] text-cyan-300">
                  Inference provider
                </p>
                <h2 class="mt-1 text-2xl font-black text-white">OpenAI Codex subscription</h2>
              </div>
              <span class={[
                "ml-auto rounded-full px-3 py-1 text-xs font-bold ring-1",
                @inference.connected && "bg-emerald-400/10 text-emerald-300 ring-emerald-300/20",
                !@inference.connected && "bg-amber-400/10 text-amber-300 ring-amber-300/20"
              ]}>
                {if(@inference.connected, do: "Connected", else: "Disconnected")}
              </span>
            </div>

            <p class="mt-5 max-w-2xl text-sm leading-6 text-slate-400">
              Every nickname and message is classified through this connection before it can be
              persisted or broadcast. Provider failures remain fail-closed in the encrypted pending queue.
            </p>

            <div
              :if={@inference.login}
              id="codex-device-login"
              class="mt-6 rounded-2xl border border-cyan-300/20 bg-slate-950/70 p-5"
            >
              <p class="text-sm font-semibold text-white">
                Finish signing in with your ChatGPT account
              </p>
              <div class="mt-4 flex flex-col gap-4 sm:flex-row sm:items-center">
                <code
                  id="codex-device-code"
                  class="rounded-xl bg-cyan-300 px-5 py-3 text-center font-mono text-2xl font-black tracking-[0.2em] text-slate-950"
                >{@inference.login.user_code}</code>
                <div class="space-y-2 text-sm">
                  <.link
                    id="codex-device-verification-link"
                    href={@inference.login.verification_url}
                    target="_blank"
                    rel="noreferrer"
                    class="inline-flex items-center gap-2 font-bold text-cyan-300 transition hover:text-cyan-200"
                  >
                    Open ChatGPT device login
                    <.icon name="hero-arrow-top-right-on-square" class="size-4" />
                  </.link>
                  <p class="text-slate-500">The code expires at {@inference.login.expires_at} UTC.</p>
                </div>
              </div>
              <button
                id="cancel-inference-login"
                type="button"
                phx-click="cancel-inference-login"
                class="mt-5 rounded-xl border border-slate-700 px-4 py-2 text-sm font-semibold text-slate-300 transition hover:border-rose-400/60 hover:text-rose-300"
              >
                Cancel device login
              </button>
            </div>

            <.form
              :if={!@inference.connected && is_nil(@inference.login)}
              for={@inference_form}
              id="inference-connect-form"
              phx-submit="start-inference-login"
              class="mt-6 flex flex-col gap-3 sm:flex-row sm:items-end"
            >
              <.input
                field={@inference_form[:model]}
                type="select"
                label="Moderation model"
                options={Enum.map(@inference_models, &{inference_model_label(&1), &1})}
                class="block w-full rounded-xl border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm text-white focus:border-cyan-400 focus:outline-none focus:ring-2 focus:ring-cyan-400/20"
              />
              <button
                id="start-inference-login"
                class="mb-px inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-cyan-300 px-5 py-2.5 text-sm font-black text-slate-950 transition hover:-translate-y-0.5 hover:bg-cyan-200 disabled:cursor-wait disabled:opacity-60"
                phx-disable-with="Requesting code…"
              >
                <.icon name="hero-link" class="size-4" /> Connect with device code
              </button>
            </.form>

            <.form
              :if={@inference.connected}
              for={@inference_form}
              id="inference-model-form"
              phx-submit="change-inference-model"
              class="mt-6 flex flex-col gap-3 sm:flex-row sm:items-end"
            >
              <.input
                field={@inference_form[:model]}
                type="select"
                label="Active moderation model"
                options={Enum.map(@inference_models, &{inference_model_label(&1), &1})}
                class="block w-full rounded-xl border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm text-white focus:border-cyan-400 focus:outline-none focus:ring-2 focus:ring-cyan-400/20"
              />
              <button
                id="save-inference-model"
                class="mb-px min-h-11 rounded-xl border border-cyan-300/30 px-5 py-2.5 text-sm font-bold text-cyan-200 transition hover:border-cyan-300 hover:bg-cyan-300/10 disabled:cursor-wait disabled:opacity-60"
                phx-disable-with="Verifying…"
              >
                Verify and use model
              </button>
            </.form>
          </div>

          <aside class="rounded-2xl border border-slate-800 bg-slate-950/60 p-5">
            <h3 class="text-sm font-bold text-white">Connection health</h3>
            <dl id="inference-status" class="mt-4 space-y-4 text-sm">
              <div>
                <dt class="text-slate-500">Model</dt>
                <dd class="mt-1 font-mono text-slate-200">{@inference.model}</dd>
              </div>
              <div>
                <dt class="text-slate-500">Last verified</dt>
                <dd class="mt-1 text-slate-200">
                  {@inference.last_verified_at || "Not yet verified"}
                </dd>
              </div>
              <div>
                <dt class="text-slate-500">Credential refresh</dt>
                <dd class="mt-1 text-slate-200">{@inference.last_refreshed_at || "Not available"}</dd>
              </div>
              <div :if={@inference.last_error_code}>
                <dt class="text-slate-500">Last error</dt>
                <dd class="mt-1 text-rose-300">
                  {humanize_inference_error(@inference.last_error_code)}
                </dd>
              </div>
            </dl>
            <button
              :if={@inference.connected}
              id="disconnect-inference"
              type="button"
              phx-click="disconnect-inference"
              data-confirm="Disconnect Codex and erase the stored credentials? Moderation will remain fail-closed until another account is connected."
              class="mt-6 w-full rounded-xl border border-rose-400/30 px-4 py-2.5 text-sm font-bold text-rose-300 transition hover:border-rose-400 hover:bg-rose-400/10"
            >
              Disconnect and revoke
            </button>
          </aside>
        </div>
      </article>

      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <.metric label="Pending checks" value={@operations.pending_count} />
        <.metric label="Pool available" value={@operations.pool.available} />
        <.metric label="Pool checked out" value={@operations.pool.checked_out} />
        <.metric label="Classifier errors" value={@operations.runtime.errors} />
      </div>
      <div class="grid gap-3 sm:grid-cols-2">
        <.metric
          label="Average classifier latency · ms"
          value={@operations.runtime.average_duration_ms}
        />
        <.metric
          label="Oldest pending · seconds"
          value={@operations.oldest_pending_age_seconds}
        />
      </div>
      <div id="moderation-category-counts" class="flex flex-wrap gap-2">
        <span
          :for={{{outcome, category}, count} <- @operations.decisions}
          class="rounded-full border border-slate-700 bg-slate-900 px-3 py-1 text-xs text-slate-300"
        >
          {outcome} · {category} · {count}
        </span>
      </div>
      <div class="overflow-hidden rounded-2xl border border-slate-800">
        <table class="w-full text-left text-sm">
          <thead class="bg-slate-900 text-slate-400">
            <tr>
              <th class="p-3">Time</th><th class="p-3">Outcome</th><th class="p-3">Category</th><th class="p-3">
                Confidence
              </th><th class="p-3">Source</th><th class="p-3">Latency</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-800">
            <tr
              :for={decision <- @decisions}
              id={"moderation-decision-#{decision.id}"}
              class="bg-slate-950 text-slate-300"
            >
              <td class="p-3">{decision.inserted_at}</td>
              <td class="p-3 font-semibold text-cyan-300">{decision.outcome}</td>
              <td class="p-3">{decision.category}</td>
              <td class="p-3">{decision.confidence}%</td>
              <td class="p-3">{decision.source}</td>
              <td class="p-3">{decision.latency_ms} ms</td>
            </tr>
            <tr :if={@decisions == []} class="bg-slate-950 text-slate-500">
              <td colspan="6" class="p-6 text-center">No classifier decisions yet.</td>
            </tr>
          </tbody>
        </table>
      </div>
      <p class="text-xs text-slate-500">
        Submitted text, visitor identity, IP data, prompts, and model reasoning are never retained here.
      </p>
    </section>
    """
  end

  defp inference_model_label("gpt-5.6-luna"), do: "GPT-5.6 Luna · fastest"
  defp inference_model_label("gpt-5.6-terra"), do: "GPT-5.6 Terra · balanced"
  defp inference_model_label("gpt-5.6-sol"), do: "GPT-5.6 Sol · highest quality"
  defp inference_model_label(model), do: model

  defp humanize_inference_error(error) do
    error |> to_string() |> String.replace("_", " ")
  end

  attr :media, :list, required: true
  attr :operations, :map, required: true
  attr :feed_status, :map, required: true

  defp media_panel(assigns) do
    ~H"""
    <section id="admin-media" class="mt-8 space-y-3">
      <div id="feed-health" class="grid gap-3 md:grid-cols-2">
        <article
          :for={source <- @feed_status}
          id={"feed-health-#{source.key}"}
          class="rounded-2xl border border-slate-800 bg-slate-900 p-5 text-sm text-slate-300"
        >
          <div class="flex flex-wrap items-center justify-between gap-3">
            <strong class="text-white">{source.name} feed</strong>
            <span>{if source.configured, do: "Configured", else: "Awaiting bootstrap"}</span>
          </div>
          <p :if={source.configured} class="mt-2 text-slate-400">
            Last success: {source.last_success_at || "—"} · Last error: {source.last_error_code ||
              "—"}
          </p>
          <p :if={source.configured} class="mt-2 text-xs text-slate-500">
            Accepted {Map.get(source.counts, "accepted", 0)} · Rejected {Map.get(
              source.counts,
              "rejected",
              0
            )} · Pending {Map.get(source.counts, "discovered", 0)}
          </p>
        </article>
      </div>
      <div id="reactor-render-health" class="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
        <.metric label="Ready clips" value={Map.get(@operations.states, "ready", 0)} />
        <.metric label="Failed clips" value={Map.get(@operations.states, "failed", 0)} />
        <.metric label="Outdated clips" value={@operations.outdated_count} />
        <.metric
          label="Reactor credential"
          value={if(@operations.reactor_configured, do: "Configured", else: "Missing")}
        />
        <.metric label="Oldest queued job · seconds" value={@operations.queue_age_seconds} />
      </div>
      <div id="media-stream-status" class="overflow-hidden rounded-2xl border border-slate-800">
        <table class="w-full text-left text-sm">
          <thead class="bg-slate-900 text-slate-400">
            <tr>
              <th class="p-3">Channel</th><th class="p-3">Feed</th><th class="p-3">Heartbeat</th><th class="p-3">
                Error
              </th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-800">
            <tr :for={stream <- @operations.streams} class="bg-slate-950 text-slate-300">
              <td class="p-3">#{stream.channel.name}</td><td class="p-3">{stream.state}</td><td class="p-3">
                {stream.last_heartbeat_at || "—"}
              </td><td class="p-3 text-rose-300">{stream.last_error || "—"}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <article
        :for={item <- @media}
        id={"media-item-#{item.id}"}
        class="rounded-2xl border border-slate-800 bg-slate-900 p-5"
      >
        <div class="flex flex-wrap items-center justify-between gap-3">
          <div>
            <p class="font-semibold text-white">#{item.channel.name} · message {item.message_id}</p>
            <p class="text-sm text-slate-400">
              {item.state} · {item.render_provider || "pending"} · version {item.encoding_version} · attempts {item.attempts}
            </p>
            <p :if={Media.outdated?(item)} class="mt-1 text-xs font-semibold text-fuchsia-300">
              Outdated · channel prompt revision {item.channel.video_prompt_revision}
            </p>
            <p :if={item.last_error} class="mt-2 max-w-3xl text-xs text-rose-300">
              {item.last_error}
            </p>
          </div>
          <div class="flex gap-3">
            <.link
              :if={item.relative_path}
              href={~p"/admin/media/#{item.id}"}
              target="_blank"
              class="text-sm text-cyan-300"
            >Play</.link>
            <button
              :if={
                item.state == "failed" or
                  (item.state in ["ready", "hidden"] and
                     (item.encoding_version < Media.encoding_version() or Media.outdated?(item)))
              }
              phx-click="retry-media"
              phx-value-id={item.id}
              class="text-sm text-amber-300"
            >Retry</button>
            <button
              :if={item.state in ["ready", "failed"]}
              id={"regenerate-media-#{item.id}"}
              phx-click="regenerate-media"
              phx-value-id={item.id}
              data-confirm="Generate a new video using the latest storyboard prompt? The current video stays available until the replacement is ready."
              class="rounded-lg border border-fuchsia-500/40 px-3 py-1.5 text-sm font-semibold text-fuchsia-300 transition hover:border-fuchsia-300 hover:bg-fuchsia-500/10 hover:text-fuchsia-100"
            >Regenerate</button>
          </div>
        </div>
      </article>
    </section>
    """
  end
end
