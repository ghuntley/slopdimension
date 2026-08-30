defmodule SlopDimension.Moderation.PendingExpiryWorker do
  use Oban.Worker, queue: :moderation, max_attempts: 1

  import Ecto.Query

  alias SlopDimension.Moderation.PendingSubmission
  alias SlopDimension.Repo

  @impl Oban.Worker
  def perform(_job) do
    now = DateTime.utc_now(:second)

    PendingSubmission
    |> where([p], p.expires_at <= ^now)
    |> order_by([p], asc: p.expires_at, asc: p.id)
    |> limit(100)
    |> select([p], p.id)
    |> Repo.all()
    |> Enum.each(&SlopDimension.Chat.resolve_pending_submission(&1, now))

    :ok
  end
end
