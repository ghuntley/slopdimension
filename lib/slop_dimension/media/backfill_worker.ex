defmodule SlopDimension.Media.BackfillWorker do
  use Oban.Worker,
    queue: :media,
    max_attempts: 5,
    unique: [period: :infinity, fields: [:worker, :args], keys: [:after_id]]

  alias SlopDimension.Media

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    after_id = Map.get(args, "after_id", 0)

    case Media.backfill_batch(after_id) do
      {:cont, next_id} ->
        %{after_id: next_id}
        |> new()
        |> Oban.insert()
        |> case do
          {:ok, _job} -> :ok
          {:error, reason} -> {:error, reason}
        end

      :done ->
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end
end
