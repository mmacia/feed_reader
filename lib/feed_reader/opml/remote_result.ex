defmodule FeedReader.OPML.RemoteResult do
  @moduledoc "Collected OPML document data with remote fetch metadata."
  alias FeedReader.Fetch
  @type t :: %__MODULE__{status: :complete | :halted, fetch: Fetch.t() | nil}
  defstruct [:root, :head, :head_info, :outlines, :private, :status, :fetch]
end
