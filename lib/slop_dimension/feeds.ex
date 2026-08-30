defmodule SlopDimension.Feeds do
  import Ecto.Query

  alias SlopDimension.Chat
  alias SlopDimension.Chat.Channel
  alias SlopDimension.Feeds.{HTTPClient, Item, Parser, PollWorker, Source}
  alias SlopDimension.Moderation
  alias SlopDimension.Moderation.{Classification, EncryptedSubmission}
  alias SlopDimension.Repo

  @default_sources [
    %{
      key: "abc-news",
      name: "ABC News",
      topic: "Latest stories from ABC News",
      feed_url: "https://www.abc.net.au/news/feed/51120/rss.xml",
      format: :rss,
      content_mode: :article_html,
      publisher_name: "ABC News",
      video_prompt:
        "Chaotic breaking-news fruit newsroom with crocodile anchors, kiwi correspondents, emergency-broadcast energy, glossy red and blue studio lighting, and frantic live-report camera moves. Preserve every reported fact and never imitate photorealistic footage.",
      feed_hosts: ["www.abc.net.au"],
      article_hosts: ["www.abc.net.au"],
      item_prefixes: ["https://www.abc.net.au/news/"],
      image_hosts: ["abc-cdn.net.au"]
    },
    %{
      key: "am-i-the-asshole",
      name: "Am I the Asshole",
      topic: "Family-safe dilemmas from r/AmItheAsshole",
      feed_url: "https://www.reddit.com/r/AmItheAsshole/.rss",
      format: :atom,
      content_mode: :embedded,
      publisher_name: "Am I the Asshole",
      video_prompt:
        "Surreal animal courtroom and reality-show dilemma: a capybara jury, banana judge, espresso witness stand, exaggerated reaction shots, split-screen social drama, and hot-pink purple chaos. Keep every person fictional and never shame the subjects.",
      feed_hosts: ["www.reddit.com"],
      article_hosts: [],
      item_prefixes: ["https://www.reddit.com/r/AmItheAsshole/"],
      image_hosts: []
    },
    %{
      key: "sports",
      name: "Sports",
      topic: "Latest sports news from FOX Sports",
      feed_url:
        "https://api.foxsports.com/v2/content/optimized-rss?partnerKey=MB0Wehpmuj2lUhuRhQaafhBjAJqaPU244mlTDK1i&aggregateId=7f83e8ca-6701-5ea0-96ee-072636b67336",
      format: :rss,
      content_mode: :embedded,
      publisher_name: "FOX Sports",
      video_prompt:
        "Hypercharged toy sports arena with animal athletes, fruit equipment, sneaker mascots, scoreboard eruptions, broadcast replay angles, stadium lasers, and triumphant slow motion. Preserve real teams, athletes, scores, and outcomes.",
      feed_hosts: ["api.foxsports.com"],
      article_hosts: [],
      item_prefixes: ["https://www.foxsports.com/stories/"],
      image_hosts: ["statics.foxsports.com", "a57.foxsports.com"]
    }
  ]

  def default_sources, do: @default_sources

  def publisher_name(source_key) when is_binary(source_key) do
    case Enum.find(@default_sources, &(&1.key == source_key)) do
      nil -> source_key
      config -> config.publisher_name
    end
  end

  def image_allowed?(source_key, url) when is_binary(source_key) and is_binary(url) do
    config = Enum.find(@default_sources, &(&1.key == source_key))
    uri = URI.parse(url)

    config && uri.scheme == "https" && is_binary(uri.host) &&
      Enum.any?(config.image_hosts, fn allowed ->
        uri.host == allowed or String.ends_with?(uri.host, ".#{allowed}")
      end)
  end

  def image_allowed?(_, _), do: false

  def ensure_default_sources do
    Repo.transaction(fn -> Enum.map(@default_sources, &ensure_source/1) end)
  end

  def ensure_default_source do
    with {:ok, sources} <- ensure_default_sources(),
         %Source{} = source <- Enum.find(sources, &(&1.key == "abc-news")) do
      {:ok, source}
    end
  end

  def enqueue_poll do
    with {:ok, sources} <- ensure_default_sources() do
      sources
      |> Enum.map(fn source ->
        %{source_id: source.id}
        |> PollWorker.new(unique: [period: 240, fields: [:worker, :args]])
        |> Oban.insert()
      end)
      |> then(&{:ok, &1})
    end
  end

  def poll_all do
    with {:ok, sources} <- ensure_default_sources() do
      Enum.each(sources, &poll(&1.id))
      :ok
    end
  end

  def poll(source_id) do
    source = Repo.get!(Source, source_id) |> Repo.preload(:channel)
    config = source_config!(source.key)
    now = DateTime.utc_now(:second)

    if source.channel.archived_at do
      {:ok, :archived}
    else
      headers = conditional_headers(source)

      case HTTPClient.fetch(source.feed_url, headers, config.feed_hosts) do
        {:ok, %Req.Response{status: 304}} ->
          mark_success(source, now)

        {:ok, %Req.Response{status: 200, body: body} = response}
        when is_binary(body) and byte_size(body) <= 2_000_000 ->
          with {:ok, entries} <- Parser.parse_feed(body, config.format, config.item_prefixes) do
            entries
            |> Enum.filter(&eligible_entry?(config, &1))
            |> Enum.reverse()
            |> Enum.each(&discover_and_process(source, config, &1))

            update_source(source, response, now)
          end

        {:ok, %Req.Response{status: status}} ->
          mark_error(source, "http_#{status}", now)

        {:error, reason} ->
          mark_error(source, error_code(reason), now)
      end
    end
  end

  def status do
    Enum.map(@default_sources, fn config ->
      case Repo.get_by(Source, key: config.key) do
        nil ->
          %{key: config.key, name: config.name, configured: false, counts: %{}}

        source ->
          counts =
            Repo.all(
              from i in Item,
                where: i.feed_source_id == ^source.id,
                group_by: i.status,
                select: {i.status, count(i.id)}
            )
            |> Map.new()

          %{
            key: config.key,
            name: config.name,
            configured: true,
            last_polled_at: source.last_polled_at,
            last_success_at: source.last_success_at,
            last_error_code: source.last_error_code,
            counts: counts
          }
      end
    end)
  end

  defp ensure_source(config) do
    channel = ensure_channel(config)

    %Source{}
    |> Source.changeset(%{
      key: config.key,
      name: config.name,
      feed_url: config.feed_url,
      channel_id: channel.id
    })
    |> Repo.insert(on_conflict: :nothing, conflict_target: :key)

    Source
    |> Repo.get_by!(key: config.key)
    |> Source.changeset(%{
      name: config.name,
      feed_url: config.feed_url,
      channel_id: channel.id
    })
    |> Repo.update!()
  end

  defp ensure_channel(config) do
    case Repo.get_by(Channel, system_key: config.key) || Repo.get_by(Channel, slug: config.key) do
      nil ->
        %Channel{}
        |> Channel.system_changeset(%{
          name: config.name,
          slug: config.key,
          topic: config.topic,
          video_prompt: config.video_prompt,
          system_key: config.key,
          posting_mode: "feed_only"
        })
        |> Repo.insert!()

      channel ->
        channel
        |> Ecto.Changeset.change(system_key: config.key, posting_mode: "feed_only")
        |> Repo.update!()
    end
  end

  defp discover_and_process(source, config, entry) do
    hash = :crypto.hash(:sha256, entry.guid) |> Base.url_encode64(padding: false)

    changeset =
      Item.changeset(%Item{}, %{
        feed_source_id: source.id,
        guid_hash: hash,
        source_url: entry.url,
        published_at: entry.published_at
      })

    _ =
      Repo.insert(changeset,
        on_conflict: :nothing,
        conflict_target: [:feed_source_id, :guid_hash]
      )

    item = Repo.get_by!(Item, feed_source_id: source.id, guid_hash: hash)

    if item.status == "discovered",
      do: process(item, source.channel_id, config, entry),
      else: :duplicate
  end

  defp process(item, channel_id, %{content_mode: :article_html} = config, entry) do
    with {:ok, %Req.Response{status: 200, body: html}} <-
           HTTPClient.fetch(entry.url, [], config.article_hosts),
         true <- is_binary(html) and byte_size(html) <= 2_000_000 do
      classify_and_publish(item, channel_id, config, entry, Parser.article_paragraphs(html))
    else
      _ -> processing_failed(item)
    end
  end

  defp process(item, channel_id, %{content_mode: :embedded} = config, entry) do
    classify_and_publish(item, channel_id, config, entry, entry.paragraphs || [])
  end

  defp classify_and_publish(item, channel_id, config, entry, paragraphs) do
    visible = visible_text(entry, paragraphs)

    with {:ok, %Classification{} = decision} <-
           Moderation.classify_content(config.publisher_name, visible, timeout: 30_000) do
      attrs = %{
        source_url: entry.url,
        published_at: entry.published_at,
        headline: entry.title,
        description: entry.description,
        article_paragraphs: paragraphs,
        image_url: entry.image_url,
        image_caption: entry.image_caption,
        publisher_name: config.publisher_name,
        publisher_key: config.key,
        content_fingerprint: EncryptedSubmission.fingerprint(config.publisher_name, visible)
      }

      Chat.publish_feed_item(item, channel_id, attrs, decision)
    else
      _ -> processing_failed(item)
    end
  end

  defp processing_failed(item) do
    status = if item.attempts >= 9, do: "unusable", else: "discovered"

    item
    |> Item.changeset(%{
      status: status,
      attempts: item.attempts + 1,
      last_error_code: "processing_failed",
      processed_at: if(status == "unusable", do: DateTime.utc_now(:second))
    })
    |> Repo.update()
  end

  defp eligible_entry?(%{format: :rss}, _entry), do: true

  defp eligible_entry?(%{format: :atom}, entry), do: Parser.reddit_dilemma?(entry)

  defp visible_text(entry, paragraphs),
    do: Enum.join([entry.title, entry.description, entry.image_caption | paragraphs], "\n\n")

  defp source_config!(key),
    do: Enum.find(@default_sources, &(&1.key == key)) || raise("unknown feed source")

  defp conditional_headers(source),
    do:
      []
      |> maybe_header("if-none-match", source.etag)
      |> maybe_header("if-modified-since", source.last_modified)

  defp maybe_header(headers, _name, nil), do: headers
  defp maybe_header(headers, name, value), do: [{name, value} | headers]

  defp update_source(source, response, now),
    do:
      source
      |> Source.changeset(%{
        etag: header(response, "etag"),
        last_modified: header(response, "last-modified"),
        last_polled_at: now,
        last_success_at: now,
        last_error_code: nil
      })
      |> Repo.update()

  defp mark_success(source, now),
    do:
      source
      |> Source.changeset(%{last_polled_at: now, last_success_at: now, last_error_code: nil})
      |> Repo.update()

  defp mark_error(source, code, now),
    do: source |> Source.changeset(%{last_polled_at: now, last_error_code: code}) |> Repo.update()

  defp header(response, name), do: response |> Req.Response.get_header(name) |> List.first()
  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code(_), do: "request_failed"
end
