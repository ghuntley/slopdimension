ExUnit.start()

excluded_tags =
  []
  |> then(fn tags ->
    if System.get_env("MEDIA_SYSTEM_TESTS") in ~w(true 1), do: tags, else: [:media_system | tags]
  end)
  |> then(fn tags ->
    if System.get_env("REACTOR_INTEGRATION_TESTS") in ~w(true 1),
      do: tags,
      else: [:reactor_integration | tags]
  end)

ExUnit.configure(exclude: excluded_tags)

Ecto.Adapters.SQL.Sandbox.mode(SlopDimension.Repo, :manual)
