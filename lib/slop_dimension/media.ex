defmodule SlopDimension.Media do
  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias SlopDimension.Chat.{Channel, Message}

  alias SlopDimension.Media.{
    ChannelActor,
    ChannelStream,
    EncodeWorker,
    MediaReaction,
    MessageMedia,
    Renderer,
    Storyboard,
    Storage
  }

  alias SlopDimension.Repo

  @width 1280
  @height 720
  @encoding_version 5
  @storyboard_version Storyboard.version()
  @viewer_queue_limit 100

  def enabled?, do: Application.get_env(:slop_dimension, :media_enabled, false)
  def encoder_enabled?, do: Application.get_env(:slop_dimension, :media_encoder_enabled, false)

  def coordinator_enabled?,
    do: Application.get_env(:slop_dimension, :media_coordinator_enabled, false)

  def storage_required?, do: encoder_enabled?() or coordinator_enabled?()
  def encoding_version, do: @encoding_version

  def outdated?(%MessageMedia{channel: %Channel{} = channel} = media),
    do: outdated_media?(media, channel)

  def topic(channel_id), do: "media:#{channel_id}"
  def playback_topic(channel_id), do: "media_playback:#{channel_id}"

  def viewer_reaction(media_id, visitor_id)
      when is_integer(media_id) and is_binary(visitor_id) do
    visitor_id = SlopDimension.Accounts.canonical_visitor_id(visitor_id)

    case Repo.get_by(MediaReaction, message_media_id: media_id, visitor_id: visitor_id) do
      nil -> nil
      reaction -> reaction.kind
    end
  end

  def reaction_counts(media_id) when is_integer(media_id) do
    counts =
      MediaReaction
      |> where([reaction], reaction.message_media_id == ^media_id)
      |> group_by([reaction], reaction.kind)
      |> select([reaction], {reaction.kind, count(reaction.id)})
      |> Repo.all()
      |> Map.new()

    %{like: Map.get(counts, "like", 0), dislike: Map.get(counts, "dislike", 0)}
  end

  def record_reaction(channel_id, media_id, visitor_id, kind)
      when is_integer(channel_id) and is_integer(media_id) and is_binary(visitor_id) and
             visitor_id != "" and kind in ["like", "dislike"] do
    visitor_id = SlopDimension.Accounts.canonical_visitor_id(visitor_id)

    Repo.transaction(fn ->
      case current_reactable_media(channel_id, media_id) do
        nil -> Repo.rollback(:not_current)
        _media -> persist_reaction(media_id, visitor_id, kind)
      end
    end)
  end

  def record_reaction(_channel_id, _media_id, _visitor_id, _kind),
    do: {:error, :invalid_reaction}

  def playback_snapshot(channel_id) do
    stream = ensure_stream(channel_id)

    queue_query =
      MessageMedia
      |> join(:inner, [media], message in assoc(media, :message))
      |> where([media, message], media.channel_id == ^channel_id and is_nil(message.deleted_at))
      |> where([media, _message], media.state != "hidden")
      |> pending_after_cursor(stream)
      |> exclude_current(stream.current_message_id)

    queue_count = Repo.aggregate(queue_query, :count, :id)

    queue =
      queue_query
      |> order_by([_media, message], asc: message.inserted_at, asc: message.id)
      |> limit(^@viewer_queue_limit)
      |> select([media, message], {message, media.state})
      |> Repo.all()
      |> Enum.map(fn {message, state} -> public_queue_item(message, state) end)

    %{
      now_playing: public_now_playing(stream),
      playback_kind: stream.current_playback_kind || "idle",
      queue: queue,
      queue_count: queue_count
    }
  end

  def broadcast_playback_snapshot(channel_id) do
    snapshot = playback_snapshot(channel_id)

    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      playback_topic(channel_id),
      {:playback_snapshot, channel_id, snapshot}
    )

    :ok
  end

  def mark_playing(channel_id, kind, %MessageMedia{} = media, duration_ms)
      when kind in [:live, :history] do
    update_playback(channel_id, %{
      state: "publishing",
      last_error: nil,
      current_message_id: media.message_id,
      current_playback_kind: Atom.to_string(kind),
      current_started_at: DateTime.utc_now(:second),
      current_duration_ms: duration_ms
    })
  end

  def mark_playing(channel_id, :idle, nil, duration_ms) do
    update_playback(channel_id, %{
      state: "idle",
      last_error: nil,
      current_message_id: nil,
      current_playback_kind: "idle",
      current_started_at: DateTime.utc_now(:second),
      current_duration_ms: duration_ms
    })
  end

  def clear_playback(channel_id) do
    update_playback(channel_id, %{
      current_message_id: nil,
      current_playback_kind: nil,
      current_started_at: nil,
      current_duration_ms: nil
    })
  end

  def duration_ms(body) when is_binary(body) do
    body
    |> String.graphemes()
    |> length()
    |> then(&round((4 + &1 / 18) * 1_000))
    |> min(15_000)
    |> max(4_000)
  end

  def reactor_duration_ms(:chat), do: Storyboard.duration_ms(:chat)
  def reactor_duration_ms(:feed), do: Storyboard.duration_ms(:feed)

  def advance_cursor(nil, candidate), do: candidate
  def advance_cursor(current, candidate), do: max(current, candidate)

  def advance_replay_generation(current_generation, replay_cycle),
    do: max(current_generation, replay_cycle + 1)

  def archive_state("hidden", _event), do: "hidden"
  def archive_state(_state, :encoded), do: "ready"
  def archive_state(_state, {:failed, true}), do: "failed"
  def archive_state(_state, {:failed, false}), do: "pending"

  def enqueue_for_message(%Multi{} = multi, message_key) do
    multi
    |> Multi.insert(:media, fn %{^message_key => message} ->
      MessageMedia.changeset(%MessageMedia{}, %{
        message_id: message.id,
        channel_id: message.channel_id
      })
    end)
    |> Oban.insert(:media_job, fn %{^message_key => message} ->
      EncodeWorker.new(%{
        message_id: message.id,
        encoding_version: @encoding_version,
        video_prompt_revision: channel_video_prompt_revision(message.channel_id)
      })
    end)
  end

  def get_by_message(message_id), do: Repo.get_by(MessageMedia, message_id: message_id)

  def get_media(id) do
    case Repo.get(MessageMedia, id) do
      nil -> nil
      media -> Repo.preload(media, [:message, :channel])
    end
  end

  def list_media(limit \\ 200) do
    MessageMedia
    |> order_by([m], desc: m.inserted_at, desc: m.id)
    |> limit(^limit)
    |> preload([:message, :channel])
    |> Repo.all()
  end

  def operations do
    states =
      MessageMedia
      |> group_by([m], m.state)
      |> select([m], {m.state, count(m.id)})
      |> Repo.all()
      |> Map.new()

    streams =
      ChannelStream
      |> order_by([s], asc: s.channel_id)
      |> preload(:channel)
      |> Repo.all()

    oldest_job_at =
      Oban.Job
      |> where([j], j.queue == "media" and j.state in ["available", "scheduled", "retryable"])
      |> select([j], min(j.scheduled_at))
      |> Repo.one()

    queue_age_seconds =
      if oldest_job_at, do: max(DateTime.diff(DateTime.utc_now(), oldest_job_at), 0), else: 0

    outdated_count =
      MessageMedia
      |> join(:inner, [media], channel in assoc(media, :channel))
      |> join(:inner, [media, _channel], message in assoc(media, :message))
      |> where(
        [media, channel, message],
        is_nil(message.deleted_at) and media.state != "hidden" and
          (media.encoding_version < ^@encoding_version or
             media.video_prompt_revision < channel.video_prompt_revision)
      )
      |> Repo.aggregate(:count, :id)

    %{
      states: states,
      streams: streams,
      queue_age_seconds: queue_age_seconds,
      outdated_count: outdated_count,
      reactor_configured: reactor_configured?()
    }
  end

  def reactor_configured? do
    case System.get_env("REACTOR_API_KEY") do
      key when is_binary(key) -> String.starts_with?(key, "rk_") and byte_size(key) > 8
      _other -> false
    end
  end

  def backfill do
    prepare_streams()
    run_backfill_batches(0)
  end

  def backfill_batch(after_id, limit \\ 500), do: backfill_batch(after_id, limit, [])

  def backfill_channel_batch(channel_id, video_prompt_revision, after_id, limit \\ 500) do
    case Repo.get(Channel, channel_id) do
      %Channel{video_prompt_revision: ^video_prompt_revision} ->
        backfill_batch(after_id, limit,
          channel_id: channel_id,
          video_prompt_revision: video_prompt_revision
        )

      _other ->
        :done
    end
  end

  def prompt_backfill_job(%Channel{} = channel) do
    SlopDimension.Media.BackfillWorker.new(%{
      after_id: 0,
      channel_id: channel.id,
      video_prompt_revision: channel.video_prompt_revision
    })
  end

  def channel_video_prompt_revision(channel_id) do
    Repo.one!(
      from channel in Channel,
        where: channel.id == ^channel_id,
        select: channel.video_prompt_revision
    )
  end

  defp backfill_batch(after_id, limit, opts) do
    channel_id = Keyword.get(opts, :channel_id)
    if after_id == 0, do: prepare_streams()

    query =
      Message
      |> where([m], m.id > ^after_id and is_nil(m.deleted_at))
      |> order_by([m], asc: m.id)
      |> limit(^limit)
      |> preload(:channel)

    query = if channel_id, do: where(query, [m], m.channel_id == ^channel_id), else: query
    messages = Repo.all(query)

    result =
      Enum.reduce_while(messages, :ok, fn message, :ok ->
        case get_by_message(message.id) do
          nil ->
            case insert_backfill(message) do
              {:ok, _changes} -> {:cont, :ok}
              {:error, _step, reason, _changes} -> {:halt, {:error, reason}}
            end

          %MessageMedia{} = media ->
            if outdated_media?(media, message.channel) do
              case enqueue_encoding_upgrade(message) do
                {:ok, _job} -> {:cont, :ok}
                {:error, reason} -> {:halt, {:error, reason}}
              end
            else
              {:cont, :ok}
            end

          _media ->
            {:cont, :ok}
        end
      end)

    case {result, List.last(messages)} do
      {{:error, reason}, _message} -> {:error, reason}
      {:ok, nil} -> :done
      {:ok, message} when length(messages) == limit -> {:cont, message.id}
      {:ok, _message} -> :done
    end
  end

  defp run_backfill_batches(after_id) do
    case backfill_batch(after_id) do
      {:cont, next_id} -> run_backfill_batches(next_id)
      :done -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp prepare_streams do
    Channel
    |> Repo.all()
    |> Enum.each(&seed_stream(&1.id))
  end

  defp insert_backfill(message) do
    Multi.new()
    |> Multi.insert(
      :media,
      MessageMedia.changeset(%MessageMedia{}, %{
        message_id: message.id,
        channel_id: message.channel_id
      }),
      on_conflict: :nothing,
      conflict_target: :message_id
    )
    |> Oban.insert(
      :media_job,
      EncodeWorker.new(%{
        message_id: message.id,
        encoding_version: @encoding_version,
        video_prompt_revision: message.channel.video_prompt_revision
      })
    )
    |> Repo.transaction()
  end

  defp enqueue_encoding_upgrade(message) do
    %{
      message_id: message.id,
      encoding_version: @encoding_version,
      video_prompt_revision: message.channel.video_prompt_revision
    }
    |> EncodeWorker.new()
    |> Oban.insert()
  end

  defp outdated_media?(media, channel) do
    media.state != "hidden" and
      (media.encoding_version < @encoding_version or
         media.video_prompt_revision < channel.video_prompt_revision)
  end

  defp seed_stream(channel_id) do
    if is_nil(Repo.get_by(ChannelStream, channel_id: channel_id)) do
      %ChannelStream{}
      |> ChannelStream.changeset(%{
        channel_id: channel_id,
        last_delivered_message_id: initial_delivery_cursor_for_channel(channel_id)
      })
      |> Repo.insert(on_conflict: :nothing, conflict_target: :channel_id)
    end
  end

  defp initial_delivery_cursor_for_channel(channel_id) do
    Message
    |> where([m], m.channel_id == ^channel_id and is_nil(m.deleted_at))
    |> order_by([m], desc: m.inserted_at, desc: m.id)
    |> select([m], m.id)
    |> first()
    |> Repo.one()
  end

  def retry_changeset(%MessageMedia{state: "failed"} = media),
    do: MessageMedia.changeset(media, %{state: "pending", last_error: nil})

  def retry_changeset(%MessageMedia{state: "hidden", last_error: error} = media)
      when is_binary(error),
      do: MessageMedia.changeset(media, %{last_error: nil})

  def retry_changeset(%MessageMedia{state: "ready", encoding_version: version} = media)
      when version < @encoding_version,
      do: MessageMedia.changeset(media, %{last_error: nil})

  def retry_changeset(%MessageMedia{} = media),
    do: Ecto.Changeset.add_error(MessageMedia.changeset(media, %{}), :state, "must be failed")

  def regenerate_changeset(%MessageMedia{state: state} = media)
      when state in ["ready", "failed"] do
    next_state = if state == "failed", do: "pending", else: state

    MessageMedia.changeset(media, %{
      state: next_state,
      storyboard: nil,
      storyboard_version: nil,
      storyboard_model: nil,
      video_prompt_revision: 0,
      last_error: nil
    })
  end

  def regenerate_changeset(%MessageMedia{} = media) do
    Ecto.Changeset.add_error(
      MessageMedia.changeset(media, %{}),
      :state,
      "must be ready or failed"
    )
  end

  def encode_message(message_id, attempt, opts \\ []) do
    media = Repo.get_by!(MessageMedia, message_id: message_id)
    regenerate? = Keyword.get(opts, :regenerate, false)
    requested_prompt_revision = Keyword.get(opts, :video_prompt_revision)

    message =
      Message |> Repo.get!(message_id) |> Repo.preload([:channel, feed_item: :feed_source])

    cond do
      media.state == "hidden" and archive_exists?(media) ->
        :ok

      is_integer(requested_prompt_revision) and
          requested_prompt_revision < message.channel.video_prompt_revision ->
        :ok

      not regenerate? and media.state == "ready" and
        media.encoding_version >= @encoding_version and
        media.video_prompt_revision >= message.channel.video_prompt_revision and
          archive_exists?(media) ->
        :ok

      true ->
        do_encode(media, message, attempt, regenerate?)
    end
  end

  def ensure_system_cards do
    Enum.each(
      [idle: "Waiting for the next message", failure: "A message could not be rendered"],
      fn {kind, text} ->
        path = system_card_path(kind)

        :ok = File.mkdir_p(Path.dirname(path))
        text_path = path <> ".txt"
        temp = path <> ".tmp.mp4"
        File.write!(text_path, "SLOP DIMENSION\n\n#{text}")
        {_, 0} = run_ffmpeg(text_path, temp, 5_000)
        :ok = File.rename(temp, path)
        File.rm(text_path)
      end
    )

    :ok
  end

  def system_card_path(kind) when kind in [:idle, :failure] do
    {:ok, path} = Storage.absolute_path(Path.join("_system", "#{kind}.mp4"))
    path
  end

  defp do_encode(media, message, attempt, regenerate?) do
    replacing? =
      archive_exists?(media) and
        (media.encoding_version < @encoding_version or regenerate? or
           media.video_prompt_revision < message.channel.video_prompt_revision)

    unless replacing? do
      {_, _} =
        MessageMedia
        |> where([m], m.id == ^media.id and m.state != "hidden")
        |> Repo.update_all(set: [state: "encoding", attempts: attempt, last_error: nil])
    end

    relative = Storage.relative_path(message.channel_id, message.id, message.body)
    {:ok, destination} = Storage.absolute_path(relative)
    :ok = File.mkdir_p(Path.dirname(destination))
    temp = destination <> ".#{System.unique_integer([:positive])}.tmp.mp4"
    download = destination <> ".#{System.unique_integer([:positive])}.tmp.ts"

    try do
      with {:ok, current, storyboard, kind} <- ensure_storyboard(media, message),
           :ok <- Renderer.module().render(storyboard, download, timeout: render_timeout_ms()),
           {_, 0} <- normalize_reactor_video(download, temp, storyboard, kind),
           :ok <- probe_video(temp) do
        finish_encode(
          current,
          temp,
          relative,
          kind,
          storyboard["channel_video_prompt_revision"]
        )
      else
        {output, status} when is_integer(status) ->
          fail_encode(media, attempt, {:normalization_failed, output}, replacing?)

        {:error, reason} ->
          fail_encode(media, attempt, reason, replacing?)
      end
    after
      File.rm(download)
      File.rm(temp)
    end
  end

  defp ensure_storyboard(
         %MessageMedia{storyboard: storyboard, storyboard_version: version} = media,
         message
       )
       when is_map(storyboard) and version == @storyboard_version do
    if storyboard["channel_video_prompt_revision"] == message.channel.video_prompt_revision do
      {:ok, media, storyboard, message_kind(message)}
    else
      write_storyboard(media, message)
    end
  end

  defp ensure_storyboard(media, message), do: write_storyboard(media, message)

  defp write_storyboard(media, message) do
    kind = message_kind(message)

    writer =
      Application.get_env(
        :slop_dimension,
        :storyboard_workflow,
        SlopDimension.Media.JidoStoryboardWriter
      )

    with {:ok, %{object: object, model: model}} <-
           writer.write(storyboard_content(message, kind), kind,
             timeout: storyboard_timeout_ms(),
             creative_direction: message.channel.video_prompt
           ),
         {:ok, storyboard} <- Storyboard.validate(object, kind, message.id),
         storyboard =
           Map.put(
             storyboard,
             "channel_video_prompt_revision",
             message.channel.video_prompt_revision
           ),
         :ok <- moderate_storyboard(storyboard),
         {:ok, updated} <-
           media
           |> MessageMedia.changeset(%{
             storyboard: storyboard,
             storyboard_version: Storyboard.version(),
             storyboard_model: model
           })
           |> Repo.update() do
      {:ok, updated, storyboard, kind}
    else
      {:error, reason} -> {:error, reason}
      _other -> {:error, :storyboard_unavailable}
    end
  end

  defp moderate_storyboard(storyboard) do
    classifier =
      Application.get_env(
        :slop_dimension,
        :moderation_classifier,
        SlopDimension.Moderation.JidoClassifier
      )

    case classifier.classify("Video storyboard", Storyboard.moderation_text(storyboard),
           timeout: 3_000
         ) do
      {:ok, %{outcome: :allowed}} -> :ok
      {:ok, _decision} -> {:error, :storyboard_rejected}
      {:error, _reason} -> {:error, :storyboard_moderation_unavailable}
    end
  end

  defp storyboard_content(message, :chat), do: %{"message" => message.body}

  defp storyboard_content(message, :feed) do
    item = message.feed_item

    %{
      "publisher" => SlopDimension.Feeds.publisher_name(item.feed_source.key),
      "headline" => item.headline,
      "description" => item.description,
      "article_paragraphs" => item.article_paragraphs || []
    }
  end

  defp message_kind(%Message{feed_item: nil}), do: :chat
  defp message_kind(%Message{}), do: :feed

  defp normalize_reactor_video(input_path, output_path, storyboard, kind) do
    narration_path = output_path <> ".narration.txt"
    audio_path = output_path <> ".narration.wav"
    caption_paths = write_caption_files(output_path, storyboard["beats"])

    try do
      File.write!(narration_path, storyboard["narration"])

      with {_, 0} <- synthesize_narration(narration_path, audio_path),
           result <- mux_storyboard(input_path, audio_path, output_path, storyboard, kind) do
        result
      end
    after
      Enum.each([narration_path, audio_path | caption_paths], &File.rm/1)
    end
  end

  defp synthesize_narration(narration_path, audio_path) do
    executable = Application.fetch_env!(:slop_dimension, :media_speech_executable)
    executable = System.find_executable(executable) || executable

    System.cmd(
      executable,
      [
        "-v",
        "en-us+m3",
        "-s",
        "185",
        "-p",
        "58",
        "-a",
        "150",
        "-f",
        narration_path,
        "-w",
        audio_path
      ],
      stderr_to_stdout: true
    )
  end

  defp write_caption_files(output_path, beats) do
    beats
    |> Enum.with_index()
    |> Enum.map(fn {beat, index} ->
      path = output_path <> ".caption-#{index}.txt"
      File.write!(path, beat["caption"] |> String.upcase() |> wrap_text(30))
      path
    end)
  end

  defp mux_storyboard(input_path, audio_path, output_path, storyboard, kind) do
    duration = Storyboard.duration_ms(kind) / 1_000
    duration_arg = :erlang.float_to_binary(duration, decimals: 3)

    video_filters =
      ["pad=1280:720:0:8:black", "fps=30"] ++
        caption_filters(output_path, storyboard, duration)

    filter =
      "[0:v]#{Enum.join(video_filters, ",")}[v];" <>
        "[1:a]aresample=48000,apad,atrim=0:#{duration_arg}[a]"

    System.cmd(
      System.find_executable("ffmpeg") || "ffmpeg",
      [
        "-y",
        "-i",
        input_path,
        "-i",
        audio_path,
        "-filter_complex",
        filter,
        "-map",
        "[v]",
        "-map",
        "[a]",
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
        "-c:a",
        "aac",
        "-b:a",
        "128k",
        "-ar",
        "48000",
        "-ac",
        "2",
        "-t",
        duration_arg,
        "-movflags",
        "+faststart",
        output_path
      ],
      stderr_to_stdout: true
    )
  end

  defp caption_filters(output_path, storyboard, duration) do
    beats = storyboard["beats"]
    target_chunks = storyboard["target_chunks"]

    beats
    |> Enum.with_index()
    |> Enum.map(fn {beat, index} ->
      next = Enum.at(beats, index + 1)
      start_at = beat["at_chunk"] / target_chunks * duration
      end_at = if next, do: next["at_chunk"] / target_chunks * duration, else: duration
      caption_path = escape_filter_path(output_path <> ".caption-#{index}.txt")
      font = escape_filter_path(Application.fetch_env!(:slop_dimension, :media_font_path))

      "drawtext=fontfile='#{font}':textfile='#{caption_path}':expansion=none:" <>
        "fontcolor=white:fontsize=58:line_spacing=8:borderw=6:bordercolor=black:" <>
        "x=(w-text_w)/2:y=h-text_h-72:enable='between(t\\,#{start_at}\\,#{end_at})'"
    end)
  end

  defp escape_filter_path(path) do
    path
    |> String.replace("\\", "\\\\")
    |> String.replace(":", "\\:")
    |> String.replace("'", "\\'")
  end

  defp run_ffmpeg(text_path, output_path, duration) do
    seconds = :erlang.float_to_binary(duration / 1_000, decimals: 3)
    font = Application.fetch_env!(:slop_dimension, :media_font_path)

    filter =
      "drawtext=fontfile=#{font}:textfile=#{text_path}:reload=0:expansion=none:" <>
        "fontcolor=white:fontsize=42:line_spacing=14:x=80:y=100"

    System.cmd(
      System.find_executable("ffmpeg") || "ffmpeg",
      [
        "-y",
        "-f",
        "lavfi",
        "-i",
        "color=c=0x07111f:s=#{@width}x#{@height}:r=30:d=#{seconds}",
        "-f",
        "lavfi",
        "-i",
        "anullsrc=channel_layout=stereo:sample_rate=48000",
        "-vf",
        filter,
        "-map",
        "0:v:0",
        "-map",
        "1:a:0",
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
        "-c:a",
        "aac",
        "-b:a",
        "128k",
        "-t",
        seconds,
        "-movflags",
        "+faststart",
        output_path
      ],
      stderr_to_stdout: true
    )
  end

  defp probe_video(path) do
    executable = System.find_executable("ffprobe") || "ffprobe"

    case System.cmd(
           executable,
           [
             "-v",
             "error",
             "-show_entries",
             "stream=codec_type,codec_name,width,height,pix_fmt,sample_rate,channels",
             "-of",
             "json",
             path
           ],
           stderr_to_stdout: true
         ) do
      {json, 0} -> validate_probe(json)
      {output, _status} -> {:error, "ffprobe failed: #{String.slice(output, 0, 500)}"}
    end
  end

  defp validate_probe(json) do
    with {:ok, %{"streams" => streams}} <- Jason.decode(json),
         video when is_map(video) <- Enum.find(streams, &(&1["codec_type"] == "video")),
         audio when is_map(audio) <- Enum.find(streams, &(&1["codec_type"] == "audio")),
         "h264" <- video["codec_name"],
         @width <- video["width"],
         @height <- video["height"],
         "yuv420p" <- video["pix_fmt"],
         "aac" <- audio["codec_name"],
         "48000" <- audio["sample_rate"],
         2 <- audio["channels"] do
      :ok
    else
      _ -> {:error, "ffprobe returned an incompatible video stream"}
    end
  end

  defp finish_encode(media, temp, relative, kind, video_prompt_revision) do
    checksum = file_checksum(temp)

    {:ok, _} = Storage.publish(temp, relative)
    now = DateTime.utc_now(:second)

    {:ok, updated} =
      Repo.transaction(fn ->
        current =
          MessageMedia
          |> where([m], m.id == ^media.id)
          |> lock("FOR UPDATE")
          |> Repo.one!()

        state = archive_state(current.state, :encoded)

        current
        |> MessageMedia.changeset(%{
          state: state,
          relative_path: relative,
          checksum: checksum,
          duration_ms: reactor_duration_ms(kind),
          codec: "h264",
          width: @width,
          height: @height,
          encoded_at: now,
          encoding_version: @encoding_version,
          video_prompt_revision: video_prompt_revision,
          render_provider: "reactor",
          last_error: nil
        })
        |> Repo.update!()
      end)

    if updated.state == "ready" do
      Phoenix.PubSub.broadcast(
        SlopDimension.PubSub,
        topic(media.channel_id),
        {:media_ready, updated}
      )

      broadcast_playback_snapshot(media.channel_id)
    end

    :ok
  end

  defp fail_encode(media, attempt, output, upgrading?) do
    error = sanitized_render_error(output)
    terminal? = attempt >= 10

    current = Repo.get!(MessageMedia, media.id)

    if upgrading? and current.state in ["ready", "hidden"] do
      current
      |> MessageMedia.changeset(%{attempts: attempt, last_error: error})
      |> Repo.update!()

      if terminal?, do: :ok, else: {:error, error}
    else
      fail_new_encode(current, media, attempt, error, terminal?)
    end
  end

  defp fail_new_encode(current, media, attempt, error, terminal?) do
    next_state = archive_state(current.state, {:failed, terminal?})

    updated =
      current
      |> MessageMedia.changeset(%{
        state: next_state,
        attempts: attempt,
        last_error: error
      })
      |> Repo.update!()

    if terminal? and updated.state == "failed" do
      Phoenix.PubSub.broadcast(
        SlopDimension.PubSub,
        topic(media.channel_id),
        {:media_ready, updated}
      )

      broadcast_playback_snapshot(media.channel_id)

      :ok
    else
      {:error, error}
    end
  end

  defp sanitized_render_error({kind, _detail}) when is_atom(kind), do: Atom.to_string(kind)
  defp sanitized_render_error(kind) when is_atom(kind), do: Atom.to_string(kind)
  defp sanitized_render_error(_other), do: "renderer_failed"

  defp storyboard_timeout_ms,
    do: Application.get_env(:slop_dimension, :storyboard_timeout_ms, 30_000)

  defp render_timeout_ms,
    do: Application.get_env(:slop_dimension, :reactor_render_timeout_ms, 300_000)

  def hide_message(repo \\ Repo, message_id) do
    case get_by_message(message_id) do
      nil ->
        {:ok, nil}

      media ->
        media
        |> MessageMedia.changeset(%{state: "hidden", hidden_at: DateTime.utc_now(:second)})
        |> repo.update()
    end
  end

  def broadcast_hidden(nil), do: :ok

  def broadcast_hidden(media) do
    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      topic(media.channel_id),
      {:media_hidden, media}
    )

    broadcast_playback_snapshot(media.channel_id)
  end

  def next_for_delivery(channel_id) do
    stream = ensure_stream(channel_id)

    cursor =
      if stream.last_delivered_message_id,
        do: Repo.get(Message, stream.last_delivered_message_id),
        else: nil

    query =
      MessageMedia
      |> join(:inner, [mm], m in assoc(mm, :message))
      |> where([mm, _m], mm.channel_id == ^channel_id)
      |> where([mm, m], is_nil(m.deleted_at))

    query =
      if cursor do
        where(
          query,
          [_mm, m],
          m.inserted_at > ^cursor.inserted_at or
            (m.inserted_at == ^cursor.inserted_at and m.id > ^cursor.id)
        )
      else
        query
      end

    media =
      query
      |> order_by([mm, m], asc: m.inserted_at, asc: m.id)
      |> first()
      |> Repo.one()

    if media && media.state in ["ready", "failed"], do: media
  end

  def ensure_stream(channel_id) do
    Repo.get_by(ChannelStream, channel_id: channel_id) ||
      %ChannelStream{}
      |> ChannelStream.changeset(%{
        channel_id: channel_id,
        last_delivered_message_id: initial_delivery_cursor_for_channel(channel_id)
      })
      |> Repo.insert!(on_conflict: :nothing, conflict_target: :channel_id)
      |> then(fn _ -> Repo.get_by!(ChannelStream, channel_id: channel_id) end)
  end

  def mark_delivered(channel_id, message_id) do
    ensure_stream(channel_id)

    Repo.transaction(fn ->
      stream = lock_stream!(channel_id)
      candidate = Repo.get!(Message, message_id)

      current =
        if stream.last_delivered_message_id do
          message = Repo.get!(Message, stream.last_delivered_message_id)
          {message.inserted_at, message.id}
        end

      {_timestamp, cursor_id} = advance_cursor(current, {candidate.inserted_at, candidate.id})

      media = Repo.get_by!(MessageMedia, message_id: message_id)

      media
      |> MessageMedia.changeset(%{
        replay_generation:
          advance_replay_generation(media.replay_generation, stream.replay_cycle),
        replay_rank: MessageMedia.random_replay_rank()
      })
      |> Repo.update!()

      stream
      |> ChannelStream.changeset(%{
        last_delivered_message_id: cursor_id,
        state: "idle",
        last_error: nil,
        last_heartbeat_at: DateTime.utc_now(:second),
        current_message_id: nil,
        current_playback_kind: nil,
        current_started_at: nil,
        current_duration_ms: nil
      })
      |> Repo.update!()
    end)
    |> broadcast_after_transaction(channel_id)
  end

  def next_for_replay(channel_id) do
    ensure_stream(channel_id)

    Repo.transaction(fn ->
      stream = lock_stream!(channel_id)

      case replay_candidate(stream) do
        nil ->
          if replay_catalog_exists?(stream) do
            advanced =
              stream
              |> ChannelStream.changeset(%{replay_cycle: stream.replay_cycle + 1})
              |> Repo.update!()

            case replay_candidate(advanced) do
              nil -> nil
              media -> {media, advanced.replay_cycle}
            end
          end

        media ->
          {media, stream.replay_cycle}
      end
    end)
    |> case do
      {:ok, result} -> result
      {:error, reason} -> raise "could not select replay media: #{inspect(reason)}"
    end
  end

  def mark_replayed(channel_id, media_id, replay_cycle) do
    ensure_stream(channel_id)

    Repo.transaction(fn ->
      stream = lock_stream!(channel_id)

      media =
        MessageMedia
        |> where([mm], mm.id == ^media_id and mm.channel_id == ^channel_id)
        |> lock("FOR UPDATE")
        |> Repo.one!()

      media
      |> MessageMedia.changeset(%{
        replay_generation: advance_replay_generation(media.replay_generation, replay_cycle),
        replay_rank: MessageMedia.random_replay_rank(),
        last_replayed_at: DateTime.utc_now(:second)
      })
      |> Repo.update!()

      stream
      |> ChannelStream.changeset(%{
        last_replayed_message_id: media.message_id,
        state: "idle",
        last_error: nil,
        last_heartbeat_at: DateTime.utc_now(:second),
        current_message_id: nil,
        current_playback_kind: nil,
        current_started_at: nil,
        current_duration_ms: nil
      })
      |> Repo.update!()
    end)
    |> broadcast_after_transaction(channel_id)
  end

  def defer_replay(channel_id, media_id, replay_cycle, error) do
    result = mark_replayed(channel_id, media_id, replay_cycle)
    mark_stream_error(channel_id, error)
    result
  end

  defp replay_candidate(stream) do
    query = eligible_replay_query(stream)

    candidate =
      if stream.last_replayed_message_id do
        query
        |> where([mm, _m], mm.message_id != ^stream.last_replayed_message_id)
        |> limit(1)
        |> Repo.one()
      end

    candidate ||
      query
      |> limit(1)
      |> Repo.one()
  end

  defp replay_catalog_exists?(stream) do
    stream
    |> eligible_replay_query(false)
    |> Repo.exists?()
  end

  defp eligible_replay_query(stream, current_cycle_only? \\ true) do
    cursor =
      if stream.last_delivered_message_id,
        do: Repo.get(Message, stream.last_delivered_message_id),
        else: nil

    query =
      MessageMedia
      |> join(:inner, [mm], m in assoc(mm, :message))
      |> where([mm, m], mm.channel_id == ^stream.channel_id)
      |> where([mm, m], mm.state == "ready" and is_nil(m.deleted_at))

    query =
      if cursor do
        where(
          query,
          [_mm, m],
          m.inserted_at < ^cursor.inserted_at or
            (m.inserted_at == ^cursor.inserted_at and m.id <= ^cursor.id)
        )
      else
        where(query, false)
      end

    query =
      if current_cycle_only?,
        do: where(query, [mm, _m], mm.replay_generation <= ^stream.replay_cycle),
        else: query

    order_by(query, [mm, _m], asc: mm.replay_generation, asc: mm.replay_rank, asc: mm.id)
  end

  defp lock_stream!(channel_id) do
    ChannelStream
    |> where([stream], stream.channel_id == ^channel_id)
    |> lock("FOR UPDATE")
    |> Repo.one!()
  end

  def mark_publishing(channel_id), do: update_stream(channel_id, "publishing", nil)
  def mark_idle(channel_id), do: update_stream(channel_id, "idle", nil)

  def mark_stream_error(channel_id, error) do
    channel_id
    |> ensure_stream()
    |> ChannelStream.changeset(%{
      state: "error",
      last_error: error,
      last_heartbeat_at: DateTime.utc_now(:second),
      current_message_id: nil,
      current_playback_kind: nil,
      current_started_at: nil,
      current_duration_ms: nil
    })
    |> Repo.update()
    |> broadcast_after_update(channel_id)
  end

  defp update_stream(channel_id, state, error) do
    ensure_stream(channel_id)
    |> ChannelStream.changeset(%{
      state: state,
      last_error: error,
      last_heartbeat_at: DateTime.utc_now(:second)
    })
    |> Repo.update()
  end

  defp update_playback(channel_id, attrs) do
    result =
      channel_id
      |> ensure_stream()
      |> ChannelStream.changeset(Map.put(attrs, :last_heartbeat_at, DateTime.utc_now(:second)))
      |> Repo.update()

    broadcast_after_update(result, channel_id)
  end

  defp broadcast_after_transaction({:ok, _value} = result, channel_id) do
    broadcast_playback_snapshot(channel_id)
    result
  end

  defp broadcast_after_transaction(result, _channel_id), do: result

  defp broadcast_after_update({:ok, _value} = result, channel_id) do
    broadcast_playback_snapshot(channel_id)
    result
  end

  defp broadcast_after_update(result, _channel_id), do: result

  defp pending_after_cursor(query, %{last_delivered_message_id: nil}), do: query

  defp pending_after_cursor(query, stream) do
    cursor = Repo.get!(Message, stream.last_delivered_message_id)

    where(
      query,
      [_media, message],
      message.inserted_at > ^cursor.inserted_at or
        (message.inserted_at == ^cursor.inserted_at and message.id > ^cursor.id)
    )
  end

  defp exclude_current(query, nil), do: query

  defp exclude_current(query, message_id),
    do: where(query, [media, _message], media.message_id != ^message_id)

  defp public_now_playing(%ChannelStream{current_message_id: nil}), do: nil

  defp public_now_playing(stream) do
    case Message
         |> join(:inner, [message], media in MessageMedia, on: media.message_id == message.id)
         |> where(
           [message, media],
           message.id == ^stream.current_message_id and is_nil(message.deleted_at) and
             media.state != "hidden"
         )
         |> select([message, media], {message, media.id, media.render_provider})
         |> Repo.one() do
      nil ->
        nil

      {message, media_id, render_provider} ->
        %{
          id: message.id,
          media_id: media_id,
          nickname: message.nickname,
          body: message.body,
          inserted_at: message.inserted_at,
          kind: stream.current_playback_kind,
          started_at: stream.current_started_at,
          duration_ms: stream.current_duration_ms,
          render_kind: if(render_provider == "reactor", do: "ai_visualization", else: "legacy"),
          reactions: reaction_counts(media_id)
        }
    end
  end

  defp current_reactable_media(channel_id, media_id) do
    MessageMedia
    |> join(:inner, [media], stream in ChannelStream,
      on:
        stream.channel_id == media.channel_id and
          stream.current_message_id == media.message_id
    )
    |> join(:inner, [media, _stream], message in assoc(media, :message))
    |> join(:inner, [media, _stream, _message], channel in assoc(media, :channel))
    |> where(
      [media, _stream, message, channel],
      media.id == ^media_id and media.channel_id == ^channel_id and media.state != "hidden" and
        is_nil(message.deleted_at) and is_nil(channel.archived_at)
    )
    |> lock("FOR SHARE")
    |> Repo.one()
  end

  defp persist_reaction(media_id, visitor_id, kind) do
    case Repo.get_by(MediaReaction, message_media_id: media_id, visitor_id: visitor_id) do
      nil -> insert_reaction(media_id, visitor_id, kind)
      %{kind: ^kind} -> %{reaction: kind, delta: %{like: 0, dislike: 0}}
      reaction -> replace_reaction(reaction, kind)
    end
  end

  defp insert_reaction(media_id, visitor_id, kind) do
    reaction = %MediaReaction{message_media_id: media_id, visitor_id: visitor_id}

    case reaction |> MediaReaction.changeset(%{kind: kind}) |> Repo.insert() do
      {:ok, _reaction} ->
        %{reaction: kind, delta: reaction_delta(nil, kind)}

      {:error, _changeset} ->
        MediaReaction
        |> Repo.get_by!(message_media_id: media_id, visitor_id: visitor_id)
        |> replace_or_keep_reaction(kind)
    end
  end

  defp replace_or_keep_reaction(%{kind: kind}, kind),
    do: %{reaction: kind, delta: %{like: 0, dislike: 0}}

  defp replace_or_keep_reaction(reaction, kind), do: replace_reaction(reaction, kind)

  defp replace_reaction(reaction, kind) do
    previous = reaction.kind
    {:ok, _reaction} = reaction |> MediaReaction.changeset(%{kind: kind}) |> Repo.update()
    %{reaction: kind, delta: reaction_delta(previous, kind)}
  end

  defp reaction_delta(previous, current) do
    %{
      like: delta_for("like", previous, current),
      dislike: delta_for("dislike", previous, current)
    }
  end

  defp delta_for(kind, previous, current) do
    if(current == kind, do: 1, else: 0) - if previous == kind, do: 1, else: 0
  end

  defp public_queue_item(message, state) do
    %{
      id: message.id,
      nickname: message.nickname,
      body: message.body,
      inserted_at: message.inserted_at,
      status: public_media_status(state)
    }
  end

  defp public_media_status(state) when state in ["pending", "encoding"], do: "encoding"
  defp public_media_status("ready"), do: "ready"
  defp public_media_status("failed"), do: "fallback_ready"

  def start_channel(%Channel{} = channel) do
    DynamicSupervisor.start_child(SlopDimension.Media.ChannelSupervisor, {ChannelActor, channel})
    |> case do
      {:error, {:already_started, _}} -> :ok
      other -> other
    end
  end

  def stop_channel(channel_id) do
    case Registry.lookup(SlopDimension.Media.Registry, channel_id) do
      [{pid, _}] -> GenServer.stop(pid, :normal)
      [] -> :ok
    end
  end

  def publish_url(channel),
    do:
      Application.fetch_env!(:slop_dimension, :media_rtsp_publish_base_url) <> "/" <> channel.slug

  def public_rtsp_url(channel),
    do:
      Application.fetch_env!(:slop_dimension, :media_rtsp_public_base_url) <> "/" <> channel.slug

  def hls_path(channel),
    do:
      Application.fetch_env!(:slop_dimension, :media_hls_base_path) <>
        "/" <> channel.slug <> "/index.m3u8"

  def archive_path(%MessageMedia{relative_path: path}) when is_binary(path),
    do: Storage.absolute_path(path)

  def archive_path(_), do: {:error, :not_ready}

  defp archive_exists?(%MessageMedia{relative_path: nil}), do: false

  defp archive_exists?(media) do
    with {:ok, path} <- archive_file(media),
         checksum when is_binary(checksum) <- media.checksum do
      file_checksum(path) == checksum
    else
      _ -> false
    end
  end

  defp archive_file(media) do
    with {:ok, path} <- archive_path(media),
         true <- File.regular?(path) do
      {:ok, path}
    end
  end

  def wrap_text(text, width) when is_binary(text) and is_integer(width) and width > 0 do
    text
    |> String.split(" ")
    |> Enum.flat_map(&word_chunks(&1, width))
    |> Enum.reduce([""], fn word, [line | rest] ->
      candidate = String.trim(line <> " " <> word)
      if String.length(candidate) <= width, do: [candidate | rest], else: [word, line | rest]
    end)
    |> Enum.reverse()
    |> Enum.join("\n")
  end

  defp word_chunks(word, width) do
    word
    |> String.graphemes()
    |> Enum.chunk_every(width)
    |> Enum.map(&Enum.join/1)
  end

  defp file_checksum(path) do
    path
    |> File.stream!([], 64 * 1024)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end
end
