defmodule SlopDimension.Accounts.UserNotifier do
  @callback deliver_magic_link(String.t(), String.t()) :: :ok | {:error, term()}
end
