defmodule SlopDimension.Moderation.ClassifierStats do
  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def record(result, duration_ms), do: GenServer.cast(__MODULE__, {:record, result, duration_ms})
  def snapshot, do: GenServer.call(__MODULE__, :snapshot)

  @impl true
  def init(_opts), do: {:ok, %{requests: 0, errors: 0, total_duration_ms: 0, outcomes: %{}}}

  @impl true
  def handle_cast({:record, result, duration_ms}, state) do
    {outcome, category, error?} =
      case result do
        {:ok, %{outcome: outcome, category: category}} -> {outcome, category, false}
        {:error, _reason} -> {:error, "unavailable", true}
      end

    key = {outcome, category}

    {:noreply,
     %{
       state
       | requests: state.requests + 1,
         errors: state.errors + if(error?, do: 1, else: 0),
         total_duration_ms: state.total_duration_ms + max(duration_ms, 0),
         outcomes: Map.update(state.outcomes, key, 1, &(&1 + 1))
     }}
  end

  @impl true
  def handle_call(:snapshot, _from, state) do
    average = if state.requests == 0, do: 0, else: div(state.total_duration_ms, state.requests)
    {:reply, Map.put(state, :average_duration_ms, average), state}
  end
end
