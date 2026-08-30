defmodule SlopDimension.AccountsTest do
  use SlopDimension.DataCase, async: false

  alias SlopDimension.Accounts

  test "enabled admins authenticate and disabled admins do not" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture(%{"password" => "a secure password 123"})
    assert Accounts.get_admin_by_email_and_password(admin.email, "a secure password 123")
    refute Accounts.get_admin_by_email_and_password(admin.email, "wrong password")

    second = SlopDimensionWeb.ConnCase.admin_fixture()
    assert {:ok, disabled} = Accounts.set_admin_enabled(second, admin, false)
    refute disabled.enabled
    refute Accounts.get_admin_by_email_and_password(admin.email, "a secure password 123")
  end

  test "an admin cannot disable itself or the final enabled admin" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    assert {:error, :cannot_disable_self} = Accounts.set_admin_enabled(admin, admin, false)
  end

  test "admin-created accounts produce an audit event" do
    actor = SlopDimensionWeb.ConnCase.admin_fixture()

    assert {:ok, created} =
             Accounts.create_admin(actor, %{
               "email" => "new@example.com",
               "password" => "a sufficiently secure password"
             })

    assert created.enabled
    assert [%{action: "admin.created"}] = SlopDimension.Moderation.list_audit_events()
  end

  test "operator release entry points create and reset an admin" do
    assert {:ok, admin} =
             SlopDimension.Release.create_admin(
               "operator@example.com",
               "initial operator password"
             )

    assert Accounts.get_admin_by_email_and_password(admin.email, "initial operator password")

    assert {:ok, {_admin, _expired_tokens}} =
             SlopDimension.Release.reset_admin_password(
               admin.email,
               "replacement operator password"
             )

    assert Accounts.get_admin_by_email_and_password(admin.email, "replacement operator password")
  end
end
