defmodule SlopDimension.Media.EncodeWorker do
  use Oban.Worker,
    queue: :media,
    max_attempts: 10,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:message_id, :encoding_version, :video_prompt_revision]
    ]

  alias SlopDimension.Media

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"message_id" => message_id} = args, attempt: attempt}) do
    Media.encode_message(message_id, attempt,
      regenerate: args["regenerate"] == true,
      video_prompt_revision: args["video_prompt_revision"]
    )
  end
end
