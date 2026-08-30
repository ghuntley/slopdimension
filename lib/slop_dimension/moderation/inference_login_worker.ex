defmodule SlopDimension.Moderation.InferenceLoginWorker do
  use Oban.Worker, queue: :moderation, max_attempts: 120

  alias SlopDimension.Moderation

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"attempt_id" => attempt_id}}) do
    case Moderation.get_active_inference_login(attempt_id) do
      {:ok, attempt} -> poll(attempt)
      {:error, :expired} -> :ok
      {:error, :inactive} -> :ok
      {:error, _reason} -> {:error, :inference_login_unavailable}
    end
  end

  defp poll(attempt) do
    oauth =
      Application.get_env(
        :slop_dimension,
        :inference_oauth_client,
        SlopDimension.Moderation.InferenceOAuth
      )

    case oauth.poll_device_code(attempt.device_auth_id, attempt.user_code) do
      {:pending, :authorization_pending} -> {:snooze, attempt.interval_seconds}
      {:pending, :slow_down} -> Moderation.slow_inference_login(attempt)
      {:ok, authorization} -> complete(attempt, authorization, oauth)
      {:error, reason} -> Moderation.fail_inference_login(attempt, reason)
    end
  end

  defp complete(attempt, authorization, oauth) do
    with {:ok, credentials} <-
           oauth.exchange_code(authorization.authorization_code, authorization.code_verifier),
         :ok <- Moderation.complete_inference_login(attempt, credentials) do
      :ok
    else
      {:error, reason} -> Moderation.fail_inference_login(attempt, reason)
    end
  end
end
