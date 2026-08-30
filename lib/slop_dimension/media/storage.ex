defmodule SlopDimension.Media.Storage do
  @moduledoc false

  def root, do: Application.fetch_env!(:slop_dimension, :media_archive_root)

  def validate_root! do
    archive_root = root()

    unless Path.type(archive_root) == :absolute and File.dir?(archive_root) do
      raise "MEDIA_ARCHIVE_ROOT must be an existing absolute directory"
    end

    probe = Path.join(archive_root, ".write-probe-#{System.unique_integer([:positive])}")

    case File.write(probe, "ok", [:exclusive]) do
      :ok ->
        File.rm!(probe)
        :ok

      {:error, reason} ->
        raise "MEDIA_ARCHIVE_ROOT is not writable: #{inspect(reason)}"
    end
  end

  def relative_path(channel_id, message_id, body) do
    digest = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower) |> binary_part(0, 16)
    Path.join(["channels", to_string(channel_id), "#{message_id}-#{digest}.mp4"])
  end

  def absolute_path(relative) when is_binary(relative) do
    expanded_root = Path.expand(root())
    expanded = Path.expand(relative, expanded_root)

    if (expanded == expanded_root or String.starts_with?(expanded, expanded_root <> "/")) and
         not symlinked_component?(expanded_root, expanded) do
      {:ok, expanded}
    else
      {:error, :unsafe_path}
    end
  end

  def publish(temp_path, relative) do
    with {:ok, destination} <- absolute_path(relative),
         :ok <- File.mkdir_p(Path.dirname(destination)),
         :ok <- File.rename(temp_path, destination) do
      {:ok, destination}
    end
  end

  defp symlinked_component?(root, path) do
    path
    |> Path.relative_to(root)
    |> Path.split()
    |> Enum.drop(-1)
    |> Enum.reduce_while(root, fn component, current ->
      candidate = Path.join(current, component)

      case File.lstat(candidate) do
        {:ok, %{type: :symlink}} -> {:halt, true}
        {:ok, _stat} -> {:cont, candidate}
        {:error, :enoent} -> {:halt, false}
        {:error, _reason} -> {:halt, true}
      end
    end)
    |> case do
      true -> true
      _path_or_false -> false
    end
  end
end
