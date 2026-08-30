defmodule SlopDimension.Repo.Migrations.AddChannelVideoPrompts do
  use Ecto.Migration

  def change do
    alter table(:channels) do
      add :video_prompt, :text
      add :video_prompt_revision, :integer, null: false, default: 1
    end

    alter table(:message_media) do
      add :video_prompt_revision, :integer, null: false, default: 0
    end

    execute(
      """
      UPDATE channels
      SET video_prompt = CASE system_key
        WHEN 'abc-news' THEN 'Chaotic breaking-news fruit newsroom with crocodile anchors, kiwi correspondents, emergency-broadcast energy, glossy red and blue studio lighting, and frantic live-report camera moves. Preserve every reported fact and never imitate photorealistic footage.'
        WHEN 'am-i-the-asshole' THEN 'Surreal animal courtroom and reality-show dilemma: a capybara jury, banana judge, espresso witness stand, exaggerated reaction shots, split-screen social drama, and hot-pink purple chaos. Keep every person fictional and never shame the subjects.'
        WHEN 'sports' THEN 'Hypercharged toy sports arena with animal athletes, fruit equipment, sneaker mascots, scoreboard eruptions, broadcast replay angles, stadium lasers, and triumphant slow motion. Preserve real teams, athletes, scores, and outcomes.'
        ELSE 'Channel identity: "' || name || '" (' || slug || '). Build a distinct recurring visual world around this topic: "' || COALESCE(NULLIF(topic, ''), 'open channel conversation') || '". Give it its own palette, cast, props, and camera language while varying every clip.'
      END
      """,
      "UPDATE channels SET video_prompt = NULL"
    )

    alter table(:channels) do
      modify :video_prompt, :text, null: false
    end
  end
end
