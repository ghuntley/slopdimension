defmodule SlopDimension.Media.StoryboardWriter do
  @moduledoc false

  @callback write(map(), :chat | :feed, keyword()) ::
              {:ok, %{object: map(), model: String.t()}} | {:error, term()}
end
