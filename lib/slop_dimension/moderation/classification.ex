defmodule SlopDimension.Moderation.Classification do
  @categories ~w(safe hate_or_harassment sexual_or_nudity violence_or_threat self_harm illegal_or_drugs personal_data profanity_or_mature spam_or_scam uncertain)
  @policy_version "family-safe-v1"
  @confidence_threshold 85

  @enforce_keys [:outcome, :category, :flags, :confidence, :policy_version, :model, :latency_ms]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          outcome: :allowed | :rejected,
          category: String.t(),
          flags: [String.t()],
          confidence: non_neg_integer(),
          policy_version: String.t(),
          model: String.t(),
          latency_ms: non_neg_integer()
        }

  def categories, do: @categories
  def policy_version, do: @policy_version

  def from_object(object, model, latency_ms) when is_map(object) do
    decision = value(object, "decision")
    category = value(object, "primary_category")
    flags = value(object, "flags")
    confidence = value(object, "confidence")

    with true <- decision in ["allow", "reject"],
         true <- category in @categories,
         true <- is_list(flags) and Enum.all?(flags, &(&1 in @categories and &1 != "safe")),
         true <- is_integer(confidence) and confidence in 0..100 do
      outcome =
        if decision == "allow" and category == "safe" and flags == [] and
             confidence >= @confidence_threshold,
           do: :allowed,
           else: :rejected

      category = if outcome == :rejected and category == "safe", do: "uncertain", else: category

      {:ok,
       %__MODULE__{
         outcome: outcome,
         category: category,
         flags: flags,
         confidence: confidence,
         policy_version: @policy_version,
         model: to_string(model),
         latency_ms: max(latency_ms, 0)
       }}
    else
      _ -> {:error, :invalid_classification}
    end
  end

  def from_object(_object, _model, _latency_ms), do: {:error, :invalid_classification}

  defp value(map, key) do
    atom_key = String.to_existing_atom(key)
    Map.get(map, key, Map.get(map, atom_key))
  end
end
