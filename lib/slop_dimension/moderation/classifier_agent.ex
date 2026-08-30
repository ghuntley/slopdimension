defmodule SlopDimension.Moderation.ClassifierAgent do
  use Jido.Agent,
    name: "content_classifier",
    description: "Classifies anonymous chat content without retaining it",
    schema:
      Zoi.object(%{
        request_id: Zoi.string() |> Zoi.default(""),
        outcome: Zoi.atom() |> Zoi.default(:rejected),
        category: Zoi.string() |> Zoi.default("uncertain"),
        flags: Zoi.list(Zoi.string()) |> Zoi.default([]),
        confidence: Zoi.integer() |> Zoi.default(0),
        policy_version: Zoi.string() |> Zoi.default(""),
        model: Zoi.string() |> Zoi.default(""),
        latency_ms: Zoi.integer() |> Zoi.default(0)
      }),
    signal_routes: [{"moderation.classify", SlopDimension.Moderation.ClassifyAction}]
end
