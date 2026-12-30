defmodule FeedReader.OPML.Detector do
  @moduledoc """
  Internal bounded-prefix detector for OPML documents.

  OPML detection is separate from feed format detection. A prefix matches only
  when it contains a complete, namespace-less `opml` root start tag after an
  optional BOM, leading whitespace, declaration, prolog, or comments.
  """

  alias FeedReader.FormatDetector.RootTag
  alias FeedReader.XML.NamespaceScope

  @doc "Returns whether a bounded prefix starts with a namespace-less OPML root."
  @spec matches_prefix?(binary()) :: boolean()
  def matches_prefix?(prefix) when is_binary(prefix) do
    case RootTag.probe(prefix) do
      {:ok, %{name: "opml", attributes: attributes}} ->
        scope = NamespaceScope.new() |> NamespaceScope.enter(attributes)
        is_nil(NamespaceScope.uri(scope, ""))

      _result ->
        false
    end
  end

  def matches_prefix?(_prefix), do: false
end
