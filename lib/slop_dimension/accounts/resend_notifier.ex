defmodule SlopDimension.Accounts.ResendNotifier do
  @behaviour SlopDimension.Accounts.UserNotifier

  @impl true
  def deliver_magic_link(email, url) do
    config = Application.fetch_env!(:slop_dimension, __MODULE__)

    case Req.post(Keyword.fetch!(config, :url),
           headers: [{"authorization", "Bearer #{Keyword.fetch!(config, :api_key)}"}],
           json: %{
             from: Keyword.fetch!(config, :from),
             to: [email],
             subject: "Your SlopDimension sign-in link",
             text:
               "Open this private link to continue to SlopDimension:\n\n#{url}\n\nThis link expires in 15 minutes."
           },
           receive_timeout: 5_000,
           retry: false
         ) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      _other -> {:error, :delivery_failed}
    end
  end
end
