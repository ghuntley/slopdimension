defmodule SlopDimension.Media.Storyboard do
  @moduledoc false

  @version 3
  @chunks [0, 2, 4]

  def version, do: @version
  def target_chunks(kind) when kind in [:chat, :feed], do: 7
  def duration_ms(kind) when kind in [:chat, :feed], do: 8_000
  def schedule(kind) when kind in [:chat, :feed], do: @chunks

  def seed(message_id) when is_integer(message_id) do
    <<value::unsigned-32, _rest::binary>> = :crypto.hash(:sha256, "reactor:#{message_id}")
    value
  end

  def validate(object, kind, message_id) when kind in [:chat, :feed] and is_map(object) do
    prompts = value(object, "prompts")
    captions = value(object, "captions")
    narration = object |> value("narration") |> normalized_text()
    expected = schedule(kind)

    with true <- is_list(prompts) and length(prompts) == length(expected),
         true <- is_list(captions) and length(captions) == length(expected),
         true <- valid_narration?(narration, kind),
         {:ok, beats} <- validate_beats(prompts, captions, expected) do
      {:ok,
       %{
         "version" => @version,
         "seed" => seed(message_id),
         "target_chunks" => target_chunks(kind),
         "narration" => narration,
         "beats" => beats
       }}
    else
      _other -> {:error, :invalid_storyboard}
    end
  end

  def validate(_object, _kind, _message_id), do: {:error, :invalid_storyboard}

  def moderation_text(%{"beats" => beats, "narration" => narration}) do
    [narration | Enum.flat_map(beats, &[&1["caption"], &1["prompt"]])]
    |> Enum.join("\n\n")
  end

  defp validate_beats(prompts, captions, chunks) do
    prompts
    |> Enum.zip(captions)
    |> Enum.zip(chunks)
    |> Enum.reduce_while({:ok, []}, fn {{prompt, caption}, chunk}, {:ok, beats} ->
      prompt = normalized_text(prompt)
      caption = normalized_text(caption)

      if prompt != "" and String.length(prompt) <= 900 and caption != "" and
           String.length(caption) <= 36 and caption_word_count(caption) in 2..6 do
        kind = if chunk == 0, do: "opening", else: "shot"

        {:cont,
         {:ok,
          beats ++
            [%{"kind" => kind, "at_chunk" => chunk, "prompt" => prompt, "caption" => caption}]}}
      else
        {:halt, {:error, :invalid_storyboard}}
      end
    end)
  end

  defp valid_narration?(narration, kind) do
    count = narration |> String.split(~r/\s+/, trim: true) |> length()
    narration != "" and String.length(narration) <= 420 and count in narration_word_range(kind)
  end

  defp narration_word_range(:chat), do: 5..18
  defp narration_word_range(:feed), do: 12..22

  defp caption_word_count(caption), do: caption |> String.split(~r/\s+/, trim: true) |> length()

  defp normalized_text(value) when is_binary(value), do: String.trim(value)
  defp normalized_text(_value), do: ""

  defp value(map, key), do: Map.get(map, key, Map.get(map, String.to_existing_atom(key)))
end
