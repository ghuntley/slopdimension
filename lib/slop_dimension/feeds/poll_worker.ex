defmodule SlopDimension.Feeds.PollWorker do
  use Oban.Worker, queue: :feeds, max_attempts: 5
  @impl true
  def perform(%Oban.Job{args: %{"source_id" => source_id}}),
    do: SlopDimension.Feeds.poll(source_id)

  def perform(%Oban.Job{args: %{}}) do
    SlopDimension.Feeds.poll_all()
  end
end
