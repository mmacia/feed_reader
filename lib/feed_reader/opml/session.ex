defmodule FeedReader.OPML.Session do
  @moduledoc "One-pass OPML event session with optional owned remote resource."
  alias FeedReader.Fetch
  @type t :: %__MODULE__{events: Enumerable.t(), fetch: Fetch.t() | nil, resource: map() | nil}
  defstruct events: nil, fetch: nil, resource: nil
end
