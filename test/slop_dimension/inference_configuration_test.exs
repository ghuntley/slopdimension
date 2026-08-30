defmodule SlopDimension.InferenceConfigurationTest do
  use SlopDimension.DataCase, async: false
  use Oban.Testing, repo: SlopDimension.Repo

  alias SlopDimension.Moderation

  alias SlopDimension.Moderation.{
    EncryptedInferenceCredential,
    InferenceConfig,
    InferenceCredentials,
    InferenceLoginAttempt,
    InferenceLoginWorker
  }

  setup do
    previous_oauth = Application.get_env(:slop_dimension, :inference_oauth_client)
    previous_provider = Application.get_env(:slop_dimension, :inference_provider_client)

    Application.put_env(
      :slop_dimension,
      :inference_oauth_client,
      SlopDimension.TestInferenceOAuth
    )

    Application.put_env(
      :slop_dimension,
      :inference_provider_client,
      SlopDimension.TestInferenceProvider
    )

    Application.put_env(:slop_dimension, :test_inference_pid, self())

    on_exit(fn ->
      restore_env(:inference_oauth_client, previous_oauth)
      restore_env(:inference_provider_client, previous_provider)
      Application.delete_env(:slop_dimension, :test_inference_pid)
      Application.delete_env(:slop_dimension, :test_inference_poll_result)
      Application.delete_env(:slop_dimension, :test_inference_provider_result)
      Application.delete_env(:slop_dimension, :test_inference_revoke_result)
    end)

    :ok
  end

  test "credential envelopes round trip and reject tampering" do
    credentials = SlopDimension.TestInferenceOAuth.credentials()
    encrypted = EncryptedInferenceCredential.encrypt(credentials)
    config = struct!(InferenceConfig, encrypted)

    assert {:ok, ^credentials} = EncryptedInferenceCredential.decrypt(config)

    tampered = %{
      config
      | credential_ciphertext: flip_first_byte(config.credential_ciphertext)
    }

    assert {:error, :invalid_credential_ciphertext} =
             EncryptedInferenceCredential.decrypt(tampered)

    refute inspect(encrypted) =~ "private-access-token"
    refute inspect(encrypted) =~ "private-refresh-token"
  end

  test "device login is durable, verified, activated, and audited" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()

    assert {:ok, attempt} = Moderation.start_inference_login(admin, "gpt-5.6-luna")
    assert_received :request_device_code
    assert attempt.user_code == "ABCD-EFGH"
    assert_enqueued(worker: InferenceLoginWorker, args: %{attempt_id: attempt.id})

    assert :ok =
             Moderation.complete_inference_login(
               attempt,
               SlopDimension.TestInferenceOAuth.credentials()
             )

    assert_received {:inference_classified, "System Check", "Hello, everyone!", "gpt-5.6-luna",
                     credentials, opts}

    assert credentials["access"] == "private-access-token"
    assert opts[:timeout] == 30_000

    status = Moderation.inference_status()
    assert status.connected
    assert status.model == "gpt-5.6-luna"
    assert is_nil(status.login)
    refute inspect(status) =~ "private-access-token"
    refute inspect(status) =~ "private-account-id"

    assert [%{action: "inference.connected", metadata: metadata}] =
             Moderation.list_audit_events()

    assert metadata == %{"provider" => "openai_codex", "model" => "gpt-5.6-luna"}
    refute inspect(metadata) =~ "private"

    completed = Repo.get!(InferenceLoginAttempt, attempt.id)
    assert completed.status == "connected"
    assert is_nil(completed.device_auth_id)
    assert is_nil(completed.user_code)
  end

  test "model changes test first and disconnect always erases local credentials" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, attempt} = Moderation.start_inference_login(admin, "gpt-5.6-luna")

    assert :ok =
             Moderation.complete_inference_login(
               attempt,
               SlopDimension.TestInferenceOAuth.credentials()
             )

    assert {:ok, config} = Moderation.change_inference_model(admin, "gpt-5.6-terra")
    assert config.model == "gpt-5.6-terra"

    Application.put_env(
      :slop_dimension,
      :test_inference_revoke_result,
      {:error, :revocation_failed}
    )

    assert {:ok, {:error, :revocation_failed}} = Moderation.disconnect_inference(admin)
    assert_received {:revoke, "private-refresh-token"}
    refute Moderation.inference_status().connected

    config = Repo.get_by!(InferenceConfig, singleton: true)
    assert is_nil(config.credential_ciphertext)

    assert Enum.map(Moderation.list_audit_events(), & &1.action) == [
             "inference.disconnected",
             "inference.model_changed",
             "inference.connected"
           ]
  end

  test "a failed model test preserves the active model and creates no audit" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, attempt} = Moderation.start_inference_login(admin, "gpt-5.6-luna")

    assert :ok =
             Moderation.complete_inference_login(
               attempt,
               SlopDimension.TestInferenceOAuth.credentials()
             )

    Application.put_env(
      :slop_dimension,
      :test_inference_provider_result,
      {:error, :provider_unavailable}
    )

    assert {:error, :provider_unavailable} =
             Moderation.change_inference_model(admin, "gpt-5.6-sol")

    assert Moderation.inference_status().model == "gpt-5.6-luna"
    assert Enum.map(Moderation.list_audit_events(), & &1.action) == ["inference.connected"]
  end

  test "the login worker polls, exchanges, tests, and activates without exposing codes" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, attempt} = Moderation.start_inference_login(admin, "gpt-5.6-luna")

    Application.put_env(
      :slop_dimension,
      :test_inference_poll_result,
      {:ok, %{authorization_code: "authorization-code", code_verifier: "code-verifier"}}
    )

    assert :ok = InferenceLoginWorker.perform(%Oban.Job{args: %{"attempt_id" => attempt.id}})
    assert_received {:poll_device_code, "test-device-auth-id", "ABCD-EFGH"}
    assert_received {:exchange_code, "authorization-code", "code-verifier"}
    assert Moderation.inference_status().connected

    persisted = Repo.get!(InferenceLoginAttempt, attempt.id)
    assert persisted.status == "connected"
    assert is_nil(persisted.device_auth_id)
    assert is_nil(persisted.user_code)
  end

  test "expired credentials rotate and persist before inference" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, attempt} = Moderation.start_inference_login(admin, "gpt-5.6-luna")

    credentials =
      SlopDimension.TestInferenceOAuth.credentials()
      |> Map.put(
        "expires_at",
        DateTime.utc_now(:second) |> DateTime.add(10, :second) |> DateTime.to_iso8601()
      )

    assert :ok = Moderation.complete_inference_login(attempt, credentials)

    assert {:ok, %{credentials: refreshed}} = InferenceCredentials.fetch_active()
    assert_received {:refresh, "private-refresh-token"}
    assert refreshed["access"] == "rotated-access-token"

    config = Repo.get_by!(InferenceConfig, singleton: true)
    assert config.last_refreshed_at
    assert {:ok, stored} = InferenceCredentials.decrypt(config)
    assert stored["refresh"] == "rotated-refresh-token"
  end

  defp flip_first_byte(<<first, rest::binary>>), do: <<Bitwise.bxor(first, 1), rest::binary>>

  defp restore_env(key, nil), do: Application.delete_env(:slop_dimension, key)
  defp restore_env(key, value), do: Application.put_env(:slop_dimension, key, value)
end
