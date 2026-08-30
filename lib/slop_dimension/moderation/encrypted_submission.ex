defmodule SlopDimension.Moderation.EncryptedSubmission do
  @aad "slop-dimension:pending-moderation:v1"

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

    %{ciphertext: ciphertext, nonce: nonce, auth_tag: auth_tag, key_version: 1}
  end

  def decrypt(%{ciphertext: ciphertext, nonce: nonce, auth_tag: auth_tag, key_version: 1}) do
    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           encryption_key(),
           nonce,
           ciphertext,
           @aad,
           auth_tag,
           false
         ) do
      :error -> {:error, :invalid_ciphertext}
      plaintext -> Jason.decode(plaintext)
    end
  end

  def decrypt(_submission), do: {:error, :unsupported_key_version}

  def fingerprint(nickname, body) do
    :crypto.mac(:hmac, :sha256, fingerprint_key(), nickname <> <<0>> <> body)
    |> Base.url_encode64(padding: false)
  end

  defp encryption_key, do: derive("encryption")
  defp fingerprint_key, do: derive("fingerprint")

  defp derive(purpose) do
    master = Application.fetch_env!(:slop_dimension, :moderation_queue_key)
    salt = "slop-dimension:moderation"
    pseudorandom_key = :crypto.mac(:hmac, :sha256, salt, master)
    :crypto.mac(:hmac, :sha256, pseudorandom_key, purpose <> <<1>>)
  end
end
