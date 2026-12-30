defmodule FeedReader.OPML.Result do
  @moduledoc "Collected OPML document data and termination status."
  @type t :: %__MODULE__{status: :complete | :halted}
  defstruct root: %{}, head: %{}, head_info: %{}, outlines: [], private: %{}, status: :complete
end
