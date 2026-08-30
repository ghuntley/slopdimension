defmodule SlopDimension.Moderation.RateLimiter do
  use GenServer

  @message_limit {6, 10}
  @channel_limit {3, 3600}
  @reaction_limit {8, 1}
  @auth_email_limit {3, 900}
  @max_rejections 100

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def allow?(visitor_id, action, now \\ System.system_time(:second)) do
    GenServer.call(__MODULE__, {:allow, visitor_id, action, now})
  end

  def activity, do: GenServer.call(__MODULE__, :activity)

  def merge_identity(source, target),
    do: GenServer.call(__MODULE__, {:merge_identity, source, target})

  @doc false
  def reset, do: GenServer.call(__MODULE__, :reset)

  @impl true
  def init(_opts), do: {:ok, %{buckets: %{}, rejections: []}}

  @impl true
  def handle_call({:allow, visitor_id, action, now}, _from, state) do
    {limit, window} = limits(action)
    key = {visitor_id, action}

    recent =
      state.buckets
      |> Map.get(key, [])
      |> Enum.filter(&(&1 > now - window))

    if length(recent) < limit do
      {:reply, :ok, put_in(state, [:buckets, key], [now | recent])}
    else
      rejection = %{visitor_id: visitor_id, action: action, at: now}
      state = %{state | rejections: Enum.take([rejection | state.rejections], @max_rejections)}
      {:reply, {:error, :rate_limited}, put_in(state, [:buckets, key], recent)}
    end
  end

  def handle_call(:activity, _from, state) do
    now = System.system_time(:second)

    buckets =
      Map.reject(state.buckets, fn {{_visitor, action}, timestamps} ->
        {_limit, window} = limits(action)
        Enum.all?(timestamps, &(&1 <= now - window))
      end)

    state = %{state | buckets: buckets}
    {:reply, %{active_buckets: map_size(buckets), rejections: state.rejections}, state}
  end

  def handle_call({:merge_identity, source, target}, _from, state) do
    buckets =
      Enum.reduce([:message, :channel, :reaction], state.buckets, fn action, buckets ->
        merged =
          (Map.get(buckets, {source, action}, []) ++ Map.get(buckets, {target, action}, []))
          |> Enum.uniq()
          |> Enum.sort(:desc)

        buckets |> Map.delete({source, action}) |> Map.put({target, action}, merged)
      end)

    rejections =
      Enum.map(state.rejections, fn
        %{visitor_id: ^source} = item -> %{item | visitor_id: target}
        item -> item
      end)

    {:reply, :ok, %{state | buckets: buckets, rejections: rejections}}
  end

  def handle_call(:reset, _from, _state), do: {:reply, :ok, %{buckets: %{}, rejections: []}}

  defp limits(:message), do: @message_limit
  defp limits(:channel), do: @channel_limit
  defp limits(:reaction), do: @reaction_limit
  defp limits(:auth_email), do: @auth_email_limit
end
