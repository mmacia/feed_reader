defmodule FeedReader.OPML.Metadata do
  @moduledoc """
  Builds deterministic OPML metadata values from attributes, children, and text.

  Unlike Feedex's first-value/shared-text behavior, repeated children remain
  ordered lists, text belongs to its own element, and colliding sources use an
  explicit `_attributes`/`_children`/`_text` wrapper so no value is dropped.
  """

  alias FeedReader.XML.ChildAccumulator

  @type value :: String.t() | map() | [value()]

  @doc "Builds an element value, trimming simple text and preserving collisions."
  @spec value(map(), ChildAccumulator.t(), String.t()) :: value()
  def value(attributes, %ChildAccumulator{} = children, text) when is_map(attributes) do
    children = ChildAccumulator.finalize(children)
    text = String.trim(text)

    cond do
      map_size(attributes) == 0 and map_size(children) == 0 ->
        text

      collision?(attributes, children, text) ->
        %{"_attributes" => attributes, "_children" => children, "_text" => text}

      true ->
        attributes |> Map.merge(children) |> put_text(text)
    end
  end

  @doc "Extracts the first `<head>` projection, wrapping text-only heads in a map."
  @spec head(map()) :: map()
  def head(%{"head" => [first | _rest]}), do: normalize_head(first)
  def head(%{"head" => head}), do: normalize_head(head)
  def head(_value), do: %{}

  defp normalize_head(""), do: %{}
  defp normalize_head(text) when is_binary(text), do: %{"_text" => text}
  defp normalize_head(head) when is_map(head), do: head

  defp collision?(attributes, children, text) do
    shared_key? = Enum.any?(children, fn {key, _value} -> Map.has_key?(attributes, key) end)

    shared_key? or
      (text != "" and (Map.has_key?(attributes, "_text") or Map.has_key?(children, "_text")))
  end

  defp put_text(value, ""), do: value
  defp put_text(value, text), do: Map.put(value, "_text", text)
end
