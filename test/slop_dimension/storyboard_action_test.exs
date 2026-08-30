defmodule SlopDimension.StoryboardActionTest do
  use ExUnit.Case, async: false

  alias SlopDimension.Media.StoryboardAction

  test "channel creative direction reaches the storyboard provider as a separate option" do
    previous_writer = Application.get_env(:slop_dimension, :storyboard_writer)
    previous_pid = Application.get_env(:slop_dimension, :storyboard_capture_pid)

    Application.put_env(
      :slop_dimension,
      :storyboard_writer,
      SlopDimension.TestCapturingStoryboardWriter
    )

    Application.put_env(:slop_dimension, :storyboard_capture_pid, self())

    on_exit(fn ->
      restore_env(:storyboard_writer, previous_writer)
      restore_env(:storyboard_capture_pid, previous_pid)
    end)

    assert {:ok, %{model: "test:capture", error: nil}} =
             StoryboardAction.run(
               %{
                 request_id: "request-1",
                 content: %{"message" => "quoted source"},
                 kind: :chat,
                 creative_direction: "Chrome capybaras in an aqua laundromat",
                 timeout: 2_000
               },
               %{}
             )

    assert_receive {:storyboard_write, %{"message" => "quoted source"}, :chat, opts}
    assert opts[:creative_direction] == "Chrome capybaras in an aqua laundromat"
    assert opts[:timeout] == 2_000
  end

  defp restore_env(key, nil), do: Application.delete_env(:slop_dimension, key)
  defp restore_env(key, value), do: Application.put_env(:slop_dimension, key, value)
end
