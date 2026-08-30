defmodule SlopDimension.ModerationPropertyTest do
  use SlopDimension.DataCase, async: false
  use ExUnitProperties

  alias SlopDimension.{Chat, Moderation, Repo}
  alias SlopDimension.Moderation.{AuditEvent, Ban}

  property "ban activity follows revocation and expiry" do
    check all(seconds <- integer(-10_000..10_000), revoked? <- boolean()) do
      now = DateTime.utc_now(:second)

      ban = %Ban{
        expires_at: DateTime.add(now, seconds, :second),
        revoked_at: if(revoked?, do: now)
      }

      assert Ban.active?(ban, now) == (!revoked? and seconds > 0)
    end
  end

  property "IP hashing is deterministic and never returns the raw address" do
    check all(
            a <- integer(0..255),
            b <- integer(0..255),
            c <- integer(0..255),
            d <- integer(0..255)
          ) do
      raw = "#{a}.#{b}.#{c}.#{d}"
      assert Moderation.hash_ip(raw) == Moderation.hash_ip(String.trim(raw))
      refute Moderation.hash_ip(raw) == raw
    end
  end

  property "message persistence accepts hashes but never raw IP addresses" do
    check all(
            a <- integer(0..255),
            b <- integer(0..255),
            c <- integer(0..255),
            d <- integer(0..255),
            max_runs: 25
          ) do
      raw = "#{a}.#{b}.#{c}.#{d}"
      hash = Moderation.hash_ip(raw)

      {:ok, channel} =
        Chat.create_channel(user_scope(), %{name: "IP #{System.unique_integer([:positive])}"})

      {:ok, raw_message} =
        Chat.create_message(channel, "raw-#{channel.id}", raw, %{
          nickname: "Guest",
          body: "raw"
        })

      {:ok, hashed_message} =
        Chat.create_message(channel, "hash-#{channel.id}", hash, %{
          nickname: "Guest",
          body: "hash"
        })

      assert is_nil(raw_message.ip_hash)
      assert hashed_message.ip_hash == hash
    end
  end

  test "message removal and its audit event commit together" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated"})

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "remove me"})

    assert {:ok, removed} = Moderation.delete_message(admin, message, "House rule")
    assert removed.deleted_at
    assert Repo.aggregate(AuditEvent, :count) == 1
    assert hd(Moderation.list_audit_events()).action == "message.deleted"
  end

  test "a failed moderation mutation creates no audit event and changes no target" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Rollback"})

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "keep me"})

    assert {:error, %Ecto.Changeset{}} = Moderation.delete_message(admin, message, "   ")
    refute Chat.get_message!(message.id).deleted_at
    assert Repo.aggregate(AuditEvent, :count) == 0
  end

  test "rate limiter caps a generated visitor at six messages per window" do
    visitor = "visitor-#{System.unique_integer([:positive])}"
    now = 100_000

    assert Enum.all?(1..6, fn _ ->
             Moderation.RateLimiter.allow?(visitor, :message, now) == :ok
           end)

    assert {:error, :rate_limited} = Moderation.RateLimiter.allow?(visitor, :message, now)
    assert :ok = Moderation.RateLimiter.allow?(visitor, :message, now + 11)
  end

  test "reaction limiter allows a held interaction but bounds event batches" do
    visitor = "reaction-rate-#{System.unique_integer([:positive])}"
    now = System.system_time(:second)

    for _index <- 1..8 do
      assert Moderation.RateLimiter.allow?(visitor, :reaction, now) == :ok
    end

    assert {:error, :rate_limited} = Moderation.RateLimiter.allow?(visitor, :reaction, now)
    assert :ok = Moderation.RateLimiter.allow?(visitor, :reaction, now + 2)
  end
end
