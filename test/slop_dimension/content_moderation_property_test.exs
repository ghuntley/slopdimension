defmodule SlopDimension.ContentModerationPropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SlopDimension.Moderation.{Classification, EncryptedSubmission}

  property "only explicit confidently safe decisions are allowed" do
    check all(
            decision <- member_of(["allow", "reject"]),
            category <- member_of(Classification.categories()),
            confidence <- integer(0..100),
            flags <-
              list_of(member_of(Enum.reject(Classification.categories(), &(&1 == "safe"))),
                max_length: 3
              )
          ) do
      assert {:ok, result} =
               Classification.from_object(
                 %{
                   "decision" => decision,
                   "primary_category" => category,
                   "confidence" => confidence,
                   "flags" => flags
                 },
                 "test:model",
                 1
               )

      expected = decision == "allow" and category == "safe" and flags == [] and confidence >= 85
      assert result.outcome == :allowed == expected

      if result.outcome == :rejected do
        refute result.category == "safe"
      end
    end
  end

  property "fingerprints are deterministic without containing submitted content" do
    check all(
            nickname <- string(:alphanumeric, min_length: 1, max_length: 24),
            body <- string(:alphanumeric, min_length: 1, max_length: 500)
          ) do
      fingerprint = EncryptedSubmission.fingerprint(nickname, body)
      assert fingerprint == EncryptedSubmission.fingerprint(nickname, body)
      assert byte_size(fingerprint) == 43
      refute fingerprint == nickname
      refute fingerprint == body
    end
  end
end
