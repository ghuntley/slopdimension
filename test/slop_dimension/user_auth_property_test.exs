defmodule SlopDimension.UserAuthPropertyTest do
  use SlopDimension.DataCase, async: false
  use ExUnitProperties

  alias SlopDimension.Accounts
  alias SlopDimension.Accounts.VisitorIdentityLink

  setup do
    Application.put_env(:slop_dimension, :user_notifier_test_pid, self())
    on_exit(fn -> Application.delete_env(:slop_dimension, :user_notifier_test_pid) end)
    :ok
  end

  property "repeated login merge is idempotent and resolves every source to one canonical identity" do
    check all(suffix <- StreamData.positive_integer(), max_runs: 25) do
      user = user_scope().user
      source = "generated-source-#{suffix}-#{System.unique_integer([:positive])}"
      visitor = %{id: source, nickname: "GeneratedViewer", ip_hash: nil}

      consume_link!(user.email, visitor)
      consume_link!(user.email, visitor)

      assert Accounts.canonical_visitor_id(source) == user.visitor_id

      assert Accounts.identity_ids(source) |> Enum.sort() ==
               [source, user.visitor_id] |> Enum.sort()

      assert Repo.aggregate(
               from(l in VisitorIdentityLink,
                 where: l.user_id == ^user.id and l.visitor_id == ^source
               ),
               :count
             ) == 1
    end
  end

  defp consume_link!(email, visitor) do
    :ok = Accounts.request_magic_link(email, &"http://example.test/account/magic/#{&1}")
    assert_receive {:magic_link, ^email, url}
    token = url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()
    assert {:ok, _user} = Accounts.consume_magic_link(token, visitor)
  end
end
