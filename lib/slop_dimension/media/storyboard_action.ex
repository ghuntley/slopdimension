defmodule SlopDimension.Media.StoryboardAction do
  use Jido.Action,
    name: "write_video_storyboard",
    description: "Creates a schema-constrained family-safe visual storyboard",
    schema:
      Zoi.object(%{
        request_id: Zoi.string(),
        content: Zoi.map(),
        kind: Zoi.atom(),
        creative_direction: Zoi.string(),
        timeout: Zoi.integer() |> Zoi.default(25_000)
      })

  @impl Jido.Action
  def run(params, _context) do
    writer =
      Application.get_env(
        :slop_dimension,
        :storyboard_writer,
        SlopDimension.Media.StoryboardProvider
      )

    case writer.write(params.content, params.kind,
           timeout: params.timeout,
           creative_direction: params.creative_direction
         ) do
      {:ok, %{object: object, model: model}} ->
        {:ok, %{request_id: params.request_id, result: object, model: model, error: nil}}

      {:error, _reason} ->
        {:ok,
         %{request_id: params.request_id, result: %{}, model: "unavailable", error: "unavailable"}}
    end
  end
end
