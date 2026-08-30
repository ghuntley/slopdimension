ExUnit.start()

unless System.get_env("MEDIA_SYSTEM_TESTS") in ~w(true 1) do
  ExUnit.configure(exclude: [:media_system])
end

Ecto.Adapters.SQL.Sandbox.mode(SlopDimension.Repo, :manual)
