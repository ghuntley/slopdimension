defmodule SlopDimension.Feeds.Parser do
  @max_paragraphs 4
  @max_paragraph_length 280

  @default_rss_prefixes ["https://www.abc.net.au/news/"]
  @default_atom_prefixes ["https://www.reddit.com/r/AmItheAsshole/"]

  def parse_feed(xml, format \\ :rss, item_prefixes \\ nil)

  def parse_feed(xml, :rss, item_prefixes) do
    item_prefixes = item_prefixes || @default_rss_prefixes

    with {:ok, document} <- Floki.parse_document(xml) do
      document
      |> Floki.find("item")
      |> Enum.map(&parse_rss_item/1)
      |> Enum.filter(&valid_item?(&1, item_prefixes))
      |> then(&{:ok, &1})
    end
  end

  def parse_feed(xml, :atom, item_prefixes) do
    item_prefixes = item_prefixes || @default_atom_prefixes

    with {:ok, document} <- Floki.parse_document(xml) do
      document
      |> Floki.find("entry")
      |> Enum.map(&parse_atom_entry/1)
      |> Enum.filter(&valid_item?(&1, item_prefixes))
      |> then(&{:ok, &1})
    end
  end

  def article_paragraphs(html) do
    with {:ok, document} <- Floki.parse_document(html) do
      document
      |> Floki.find("article p")
      |> bounded_paragraphs()
    else
      _ -> []
    end
  end

  def atom_paragraphs(html) do
    with {:ok, document} <- Floki.parse_fragment(html) do
      paragraphs = Floki.find(document, ".md p")
      paragraphs = if paragraphs == [], do: Floki.find(document, "p"), else: paragraphs

      paragraphs
      |> bounded_paragraphs()
      |> Enum.reject(&reddit_boilerplate?/1)
    else
      _ -> []
    end
  end

  def embedded_paragraphs(html) do
    with {:ok, document} <- Floki.parse_fragment(html) do
      blocks = Floki.find(document, "p")
      blocks = if blocks == [], do: [document], else: blocks

      blocks
      |> Enum.flat_map(&(Floki.text(&1, sep: " ") |> clean() |> chunk_text()))
      |> Enum.filter(&(String.length(&1) >= 45))
      |> Enum.take(@max_paragraphs)
    else
      _ -> []
    end
  end

  def reddit_dilemma?(entry) do
    author = String.downcase(entry.author || "")
    title = String.downcase(entry.title)

    author not in ["/u/aitamod", "u/aitamod", "aitamod"] and
      Regex.match?(~r/\b(?:aita|wibta)\b/i, entry.title) and
      not Enum.any?(
        ["monthly forum", "open forum", "meta thread", "mod post"],
        &String.contains?(title, &1)
      )
  end

  defp parse_rss_item(node) do
    title = text(node, "title")
    description = node |> text("description") |> strip_html()
    link = text(node, "link")
    guid = text(node, "guid")
    encoded = text(node, "content|encoded")

    image =
      node
      |> Floki.find("media|content[isDefault=true]")
      |> Floki.attribute("url")
      |> List.first()

    image = image || node |> Floki.find("media|content") |> Floki.attribute("url") |> List.first()

    %{
      guid: if(guid == "", do: link, else: guid),
      title: title,
      description: description,
      url: link,
      published_at: parse_rfc822(text(node, "pubdate")),
      image_url: image,
      image_caption: title,
      paragraphs: embedded_paragraphs(encoded),
      author: nil
    }
  end

  defp parse_atom_entry(node) do
    content = text(node, "content")
    paragraphs = atom_paragraphs(content)

    %{
      guid: text(node, "id"),
      title: text(node, "title"),
      description: List.first(paragraphs) || "",
      url: atom_link(node),
      published_at: parse_datetime(text(node, "published")),
      image_url: nil,
      image_caption: nil,
      paragraphs: Enum.drop(paragraphs, 1),
      author: text(node, "author name")
    }
  end

  defp atom_link(node) do
    preferred =
      node |> Floki.find("link[rel=alternate]") |> Floki.attribute("href") |> List.first()

    preferred || node |> Floki.find("link") |> Floki.attribute("href") |> List.first() || ""
  end

  defp bounded_paragraphs(nodes) do
    nodes
    |> Enum.map(&(Floki.text(&1, sep: " ") |> clean() |> truncate(@max_paragraph_length)))
    |> Enum.filter(&(String.length(&1) >= 45))
    |> Enum.take(@max_paragraphs)
  end

  defp chunk_text(""), do: []

  defp chunk_text(text) do
    {chunks, current} =
      text
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.reduce({[], ""}, fn word, {chunks, current} ->
        candidate = String.trim(current <> " " <> word)

        if String.length(candidate) > @max_paragraph_length and current != "" do
          {chunks ++ [current], word}
        else
          {chunks, candidate}
        end
      end)

    chunks ++ List.wrap(if(current == "", do: nil, else: current))
  end

  defp reddit_boilerplate?(paragraph) do
    normalized = String.downcase(paragraph)

    String.starts_with?(normalized, "submitted by") or
      normalized in ["view link", "view comments"]
  end

  defp parse_datetime(""), do: nil

  defp parse_datetime(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> DateTime.truncate(datetime, :second)
      _ -> nil
    end
  end

  defp parse_rfc822(value) do
    pattern =
      ~r/^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun), (\d{1,2}) ([A-Z][a-z]{2}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) ([+-])(\d{2})(\d{2})$/

    with [_, day, month, year, hour, minute, second, sign, offset_hour, offset_minute] <-
           Regex.run(pattern, value),
         month when is_integer(month) <- month_number(month),
         {:ok, date} <- Date.new(String.to_integer(year), month, String.to_integer(day)),
         {:ok, time} <-
           Time.new(String.to_integer(hour), String.to_integer(minute), String.to_integer(second)),
         {:ok, naive} <- NaiveDateTime.new(date, time) do
      offset = (String.to_integer(offset_hour) * 60 + String.to_integer(offset_minute)) * 60
      offset = if sign == "+", do: offset, else: -offset

      naive
      |> DateTime.from_naive!("Etc/UTC")
      |> DateTime.add(-offset, :second)
      |> DateTime.truncate(:second)
    else
      _ -> nil
    end
  end

  defp month_number(month) do
    Enum.find_index(~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec), &(&1 == month))
    |> case do
      nil -> nil
      index -> index + 1
    end
  end

  defp text(node, selector), do: node |> Floki.find(selector) |> Floki.text(sep: " ") |> clean()

  defp strip_html(value) do
    case Floki.parse_fragment(value) do
      {:ok, document} -> document |> Floki.text(sep: " ") |> clean()
      _ -> clean(value)
    end
  end

  defp clean(value) do
    value
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.replace(~r/^<!\[CDATA\[(.*)\]\]>$/u, "\\1")
    |> String.trim()
  end

  defp truncate(value, max), do: value |> String.graphemes() |> Enum.take(max) |> Enum.join()

  defp valid_item?(%{guid: guid, url: url, title: title}, item_prefixes),
    do:
      guid != "" and title != "" and
        Enum.any?(item_prefixes, &String.starts_with?(url, &1))
end
