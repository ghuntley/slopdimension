defmodule SlopDimension.TestUserNotifier do
  @behaviour SlopDimension.Accounts.UserNotifier

  @impl true
  def deliver_magic_link(email, url) do
    if pid = Application.get_env(:slop_dimension, :user_notifier_test_pid) do
      send(pid, {:magic_link, email, url})
    end

    :ok
  end
end
