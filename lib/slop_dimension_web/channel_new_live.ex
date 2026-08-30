defmodule SlopDimensionWeb.ChannelNewLive do
  use SlopDimensionWeb, :live_view

  alias SlopDimension.Chat
  alias SlopDimension.Chat.Channel
  alias SlopDimension.Moderation

  def mount(_params, session, socket) do
    visitor = %{id: session["visitor_id"], ip_hash: session["ip_hash"]}

    {:ok,
     socket
     |> assign(:page_title, "Open a channel")
     |> assign(:visitor, visitor)
     |> assign(:form, to_form(Chat.change_channel(%Channel{})))}
  end

  def handle_event("validate", %{"channel" => attrs}, socket) do
    form = %Channel{} |> Chat.change_channel(attrs) |> Map.put(:action, :validate) |> to_form()
    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("create", %{"channel" => attrs}, socket) do
    with :ok <- Moderation.allow_action(socket.assigns.current_scope.user.visitor_id, :channel),
         nil <-
           Moderation.active_ban(
             socket.assigns.current_scope.user.visitor_id,
             socket.assigns.visitor.ip_hash
           ),
         {:ok, channel} <- Chat.create_channel(socket.assigns.current_scope, attrs) do
      {:noreply, push_navigate(socket, to: ~p"/channels/#{channel.slug}")}
    else
      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "Channel creation limit reached. Try again later.")}

      %SlopDimension.Moderation.Ban{} ->
        {:noreply, put_flash(socket, :error, "This identity is banned.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}

      {:error, :unauthorized} ->
        {:noreply, push_navigate(socket, to: ~p"/account")}
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <section id="channel-new" class="mx-auto max-w-2xl">
        <p class="text-xs font-black uppercase tracking-[0.3em] text-cyan-300">New frequency</p>
        <h1 class="mt-3 text-4xl font-black text-white">Open your channel</h1>
        <p class="mt-3 text-slate-400">Broadcasting as {@current_scope.user.nickname}.</p>
        <.form
          for={@form}
          id="channel-create-form"
          phx-change="validate"
          phx-submit="create"
          class="mt-8 space-y-5 rounded-3xl border border-white/10 bg-slate-900 p-6"
        >
          <.input field={@form[:name]} label="Channel name" maxlength="50" required />
          <.input field={@form[:topic]} label="Topic" maxlength="160" />
          <.button
            phx-disable-with="Opening…"
            class="w-full rounded-xl bg-cyan-300 px-5 py-3 font-black text-slate-950"
          >Open channel</.button>
        </.form>
      </section>
    </Layouts.app>
    """
  end
end
