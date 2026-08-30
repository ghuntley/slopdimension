defmodule SlopDimension.FeedsTest do
  use SlopDimension.DataCase, async: false

  alias SlopDimension.{Chat, Feeds}
  alias SlopDimension.Feeds.Parser

  test "default source adopts one stable feed-only channel idempotently" do
    assert {:ok, first} = Feeds.ensure_default_source()
    assert {:ok, second} = Feeds.ensure_default_source()
    assert first.id == second.id

    channel = Chat.get_channel!(first.channel_id)
    assert channel.slug == "abc-news"
    assert channel.system_key == "abc-news"
    assert channel.posting_mode == "feed_only"

    assert {:error, :feed_only} =
             Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "hello"})

    assert {:ok, sources} = Feeds.ensure_default_sources()
    assert Enum.map(sources, & &1.key) == ["abc-news", "am-i-the-asshole", "sports"]

    reddit = Enum.find(sources, &(&1.key == "am-i-the-asshole"))
    reddit_channel = Chat.get_channel!(reddit.channel_id)
    assert reddit_channel.slug == "am-i-the-asshole"
    assert reddit_channel.name == "Am I the Asshole"
    assert reddit_channel.system_key == "am-i-the-asshole"
    assert reddit_channel.posting_mode == "feed_only"

    sports = Enum.find(sources, &(&1.key == "sports"))
    sports_channel = Chat.get_channel!(sports.channel_id)
    assert sports_channel.slug == "sports"
    assert sports_channel.name == "Sports"
    assert sports_channel.system_key == "sports"
    assert sports_channel.posting_mode == "feed_only"
    refute String.contains?(sports.feed_url, "_hp5_cdc")
    assert Feeds.publisher_name("sports") == "FOX Sports"

    assert Enum.map(Feeds.status(), & &1.key) == ["abc-news", "am-i-the-asshole", "sports"]
  end

  test "RSS and article parsing bounds viewer-visible content" do
    xml = """
    <rss xmlns:media="http://search.yahoo.com/mrss/"><channel><item>
      <title>Safe headline</title><description><![CDATA[<p>A short description.</p>]]></description>
      <link>https://www.abc.net.au/news/2026-08-30/safe/123</link><guid>story-123</guid>
      <media:content isDefault="true" url="https://live-production.wcms.abc-cdn.net.au/image" />
    </item></channel></rss>
    """

    assert {:ok, [item]} = Parser.parse_feed(xml)
    assert item.guid == "story-123"
    assert item.image_url =~ "abc-cdn.net.au"

    paragraphs =
      Parser.article_paragraphs(
        "<article>" <>
          Enum.map_join(
            1..8,
            "",
            &"<p>#{&1} #{String.duplicate("bounded article words ", 20)}</p>"
          ) <> "</article>"
      )

    assert length(paragraphs) == 4
    assert Enum.all?(paragraphs, &(String.length(&1) <= 280))
  end

  test "Atom parsing extracts bounded Reddit post text without retaining it as an author field" do
    content =
      "<div class=\"md\"><p>#{String.duplicate("A family-safe dilemma with enough detail. ", 10)}</p>" <>
        "<p>#{String.duplicate("A second paragraph with useful story context. ", 10)}</p></div>"

    xml = """
    <feed xmlns="http://www.w3.org/2005/Atom">
      <entry>
        <author><name>/u/private_person</name></author>
        <id>t3_safe</id>
        <link rel="alternate" href="https://www.reddit.com/r/AmItheAsshole/comments/safe/aita_for_testing/" />
        <published>2026-08-30T10:30:00+00:00</published>
        <title>AITA for testing this feed?</title>
        <content type="html"><![CDATA[#{content}]]></content>
      </entry>
    </feed>
    """

    assert {:ok, [entry]} = Parser.parse_feed(xml, :atom)
    assert entry.guid == "t3_safe"
    assert entry.published_at == ~U[2026-08-30 10:30:00Z]
    assert entry.description != ""
    assert String.length(entry.description) <= 280
    assert Parser.reddit_dilemma?(entry)

    refute Parser.reddit_dilemma?(%{entry | author: "/u/AITAMod"})
    refute Parser.reddit_dilemma?(%{entry | title: "Monthly open forum"})
  end

  test "FOX RSS parsing extracts embedded story text, publication time, and lead image" do
    story = String.duplicate("Family-safe sports reporting with useful competition details. ", 30)

    xml = """
    <rss xmlns:media="http://search.yahoo.com/mrss/"
         xmlns:content="http://purl.org/rss/1.0/modules/content/">
      <channel><item>
        <title><![CDATA[College football predictions for 2026]]></title>
        <description><![CDATA[FOX Sports previews the upcoming season.]]></description>
        <link>https://www.foxsports.com/stories/college-football/season-predictions</link>
        <guid>fox-story-123</guid>
        <pubDate>Sun, 30 Aug 2026 13:51:48 -0400</pubDate>
        <media:content url="https://statics.foxsports.com/example/lead.jpg" type="image/jpeg" />
        <content:encoded><![CDATA[#{story}]]></content:encoded>
      </item></channel>
    </rss>
    """

    assert {:ok, [item]} =
             Parser.parse_feed(xml, :rss, ["https://www.foxsports.com/stories/"])

    assert item.guid == "fox-story-123"
    assert item.title == "College football predictions for 2026"
    assert item.description == "FOX Sports previews the upcoming season."
    assert item.published_at == ~U[2026-08-30 17:51:48Z]
    assert item.image_url == "https://statics.foxsports.com/example/lead.jpg"
    assert length(item.paragraphs) == 4
    assert Enum.all?(item.paragraphs, &(String.length(&1) <= 280))

    assert {:ok, []} = Parser.parse_feed(xml, :rss, ["https://example.com/"])
  end

  test "feed image policy is source-specific and HTTPS-only" do
    assert Feeds.image_allowed?("sports", "https://statics.foxsports.com/example/lead.jpg")
    assert Feeds.image_allowed?("abc-news", "https://images.abc-cdn.net.au/example.jpg")

    refute Feeds.image_allowed?("sports", "http://statics.foxsports.com/example/lead.jpg")
    refute Feeds.image_allowed?("sports", "https://abc-cdn.net.au/example.jpg")
    refute Feeds.image_allowed?("am-i-the-asshole", "https://statics.foxsports.com/example.jpg")
  end
end
