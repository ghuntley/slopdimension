defmodule SlopDimension.Repo do
  use Ecto.Repo,
    otp_app: :slop_dimension,
    adapter: Ecto.Adapters.Postgres
end
