defmodule SlopDimension.Media.BackfillWorker do
  use Oban.Worker,
    queue: :media,
    max_attempts: 5,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:after_id, :channel_id, :video_prompt_revision],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  alias SlopDimension.Media

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    after_id = Map.get(args, "after_id", 0)

    result =
      case args do
        %{"channel_id" => channel_id, "video_prompt_revision" => revision} ->
          Media.backfill_channel_batch(channel_id, revision, after_id)

        _other ->
          Media.backfill_batch(after_id)
      end

    case result do
      {:cont, next_id} ->
        args
        |> Map.put("after_id", next_id)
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
