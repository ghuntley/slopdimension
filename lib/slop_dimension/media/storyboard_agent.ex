defmodule SlopDimension.Media.StoryboardAgent do
  use Jido.Agent,
    name: "video_storyboard_writer",
    description: "Writes visual storyboards without retaining source content",
    schema:
      Zoi.object(%{
        request_id: Zoi.string() |> Zoi.default(""),
        result: Zoi.map() |> Zoi.default(%{}),
        model: Zoi.string() |> Zoi.default(""),
        error: Zoi.string() |> Zoi.nullable() |> Zoi.default(nil)
      }),
    signal_routes: [{"media.storyboard.write", SlopDimension.Media.StoryboardAction}]
end
