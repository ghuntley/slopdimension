defmodule SlopDimension.Moderation.PendingSubmissionWorker do
  use Oban.Worker,
    queue: :moderation,
    max_attempts: 20,
    unique: [period: 900, fields: [:worker, :args]]

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"pending_submission_id" => id}}) do
    SlopDimension.Chat.resolve_pending_submission(id)
  end

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: min(attempt * 5, 60)
end
