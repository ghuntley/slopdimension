defmodule SlopDimension.Moderation.EncryptedInferenceCredential do
  @aad "slop-dimension:moderation-inference-credential:v1"

  def encrypt(payload) when is_map(payload) do
    nonce = :crypto.strong_rand_bytes(12)
    plaintext = Jason.encode!(payload)

    {ciphertext, auth_tag} =
      :crypto.crypto_one_time_aead(
        :aes_256_gcm,
        encryption_key(),
        nonce,
        plaintext,
        @aad,
        16,
        true
      )

    %{
      credential_ciphertext: ciphertext,
      credential_nonce: nonce,
      credential_auth_tag: auth_tag,
      credential_key_version: 1
    }
  end

  def decrypt(%{
        credential_ciphertext: ciphertext,
        credential_nonce: nonce,
        credential_auth_tag: auth_tag,
        credential_key_version: 1
      })
      when is_binary(ciphertext) and is_binary(nonce) and is_binary(auth_tag) do
    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           encryption_key(),
           nonce,
           ciphertext,
           @aad,
           auth_tag,
           false
         ) do
      :error -> {:error, :invalid_credential_ciphertext}
      plaintext -> Jason.decode(plaintext)
    end
  end

  def decrypt(_config), do: {:error, :unsupported_credential_key_version}

  defp encryption_key do
    Application.fetch_env!(:slop_dimension, :inference_credential_key)
  end
end
