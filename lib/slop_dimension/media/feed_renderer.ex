defmodule SlopDimension.Media.FeedRenderer do
  @width 1280
  @height 720

  def render(item, output_path) do
    slides = slides(item)
    duration = max(30, min(60, length(slides) * 8))
    files = write_slides(output_path, slides)

    text_filter =
      files
      |> Enum.with_index()
      |> Enum.map_join(",", fn {path, index} ->
        finish = if index == length(files) - 1, do: duration, else: (index + 1) * 8

        "drawtext=fontfile=#{font()}:textfile=#{path}:reload=0:expansion=none:fontcolor=white:fontsize=38:line_spacing=14:x=80:y=90:enable='between(t,#{index * 8},#{finish})'"
      end)

    image_path = download_image(item.image_url, output_path, item.feed_source.key)

    {input, filter} =
      if image_path do
        {["-loop", "1", "-framerate", "30", "-i", image_path, "-t", Integer.to_string(duration)],
         "scale=#{@width}:#{@height}:force_original_aspect_ratio=increase,crop=#{@width}:#{@height},drawbox=x=0:y=0:w=iw:h=ih:color=black@0.62:t=fill," <>
           text_filter}
      else
        {["-f", "lavfi", "-i", "color=c=0x07111f:s=#{@width}x#{@height}:r=30:d=#{duration}"],
         text_filter}
      end

    args =
      ["-y"] ++
        input ++
        [
          "-vf",
          filter,
          "-an",
          "-c:v",
          "libx264",
          "-profile:v",
          "baseline",
          "-g",
          "30",
          "-keyint_min",
          "30",
          "-sc_threshold",
          "0",
          "-pix_fmt",
          "yuv420p",
          "-movflags",
          "+faststart",
          output_path
        ]

    try do
      System.cmd(System.find_executable("ffmpeg") || "ffmpeg", args, stderr_to_stdout: true)
    after
      Enum.each(files, &File.rm/1)
      if image_path, do: File.rm(image_path)
    end
  end

  defp slides(item) do
    source_name = SlopDimension.Feeds.publisher_name(item.feed_source.key)
    intro = wrap("#{String.upcase(source_name)}\n\n#{item.headline}\n\n#{item.description}")

    [intro | Enum.map(item.article_paragraphs || [], &wrap/1)] ++
      [wrap("SOURCE\n\n#{item.source_url}")]
  end

  defp write_slides(output, slides),
    do:
      slides
      |> Enum.with_index()
      |> Enum.map(fn {slide, index} ->
        path = "#{output}.slide-#{index}.txt"
        File.write!(path, slide)
        path
      end)

  defp download_image(nil, _output, _source_key), do: nil

  defp download_image(url, output, source_key) do
    uri = URI.parse(url)

    allowed? =
      uri.scheme == "https" and is_binary(uri.host) and
        SlopDimension.Feeds.image_allowed?(source_key, url)

    if allowed? do
      case Req.get(url, redirect: false, receive_timeout: 15_000) do
        {:ok, %Req.Response{status: 200, body: body} = response}
        when is_binary(body) and byte_size(body) <= 8_000_000 ->
          type = response |> Req.Response.get_header("content-type") |> List.first() || ""

          if String.starts_with?(type, "image/") do
            path = output <> ".lead-image"
            File.write!(path, body)
            path
          else
            nil
          end

        _ ->
          nil
      end
    end
  rescue
    _ -> nil
  end

  defp wrap(text),
    do:
      text
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.reduce({[], ""}, fn word, {lines, line} ->
        candidate = String.trim(line <> " " <> word)
        if String.length(candidate) > 52, do: {lines ++ [line], word}, else: {lines, candidate}
      end)
      |> then(fn {lines, line} -> Enum.join(lines ++ [line], "\n") end)

  defp font, do: Application.fetch_env!(:slop_dimension, :media_font_path)
end
