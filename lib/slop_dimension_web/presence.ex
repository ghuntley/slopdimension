defmodule SlopDimensionWeb.Presence do
  use Phoenix.Presence, otp_app: :slop_dimension, pubsub_server: SlopDimension.PubSub
end
