defmodule SlopDimension.TestMediaRenderer do
  @behaviour SlopDimension.Media.Renderer

  @impl true
  def render(storyboard, output_path, _opts) do
    duration = if storyboard["target_chunks"] == 7, do: "8.000", else: "1.000"

    case System.cmd(
           System.find_executable("ffmpeg") || "ffmpeg",
           [
             "-y",
             "-f",
             "lavfi",
             "-i",
             "color=c=0x19324a:s=1280x704:r=24:d=#{duration}",
             "-an",
             "-c:v",
             "libx264",
             "-pix_fmt",
             "yuv420p",
             "-f",
             "mpegts",
             output_path
           ],
           stderr_to_stdout: true
         ) do
      {_, 0} -> :ok
      _other -> {:error, :renderer_failed}
    end
  end
end
