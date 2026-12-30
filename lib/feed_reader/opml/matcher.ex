defmodule FeedReader.OPML.Matcher do
  @moduledoc """
  Namespace-aware structural matching for OPML elements and core attributes.

  Structural elements must be unprefixed and have no default namespace.
  Attributes match only when unprefixed, so a foreign default namespace does
  not hide namespace-less attributes. Outlines are accepted only as direct
  children of `body` or category outlines; feed outlines are leaves, and
  unrelated attributes remain available as raw SAX attributes.
  """

  alias FeedReader.XML.{Name, NamespaceScope}

  @core_attributes ~w(xmlUrl type text title)

  @doc "Matches a namespace-less element with the given local name."
  @spec element?(String.t(), NamespaceScope.t(), String.t()) :: boolean()
  def element?(name, %NamespaceScope{} = scope, local)
      when is_binary(name) and is_binary(local) do
    unprefixed?(name) and Name.element(name, scope) == {nil, local}
  end

  def element?(_name, _scope, _local), do: false

  @doc "Matches an unprefixed attribute with the given local name."
  @spec attribute?(String.t(), NamespaceScope.t(), String.t()) :: boolean()
  def attribute?(name, %NamespaceScope{} = scope, local)
      when is_binary(name) and is_binary(local) do
    unprefixed?(name) and Name.attribute(name, scope) == {nil, local}
  end

  def attribute?(_name, _scope, _local), do: false

  @doc "Matches an unprefixed OPML core attribute."
  @spec core_attribute?(String.t(), NamespaceScope.t()) :: boolean()
  def core_attribute?(name, scope), do: attribute?(name, scope, name) and name in @core_attributes

  @doc "Checks whether an element is an accepted category outline container."
  @spec category_outline?(String.t(), NamespaceScope.t(), [{String.t(), String.t()}]) ::
          boolean()
  def category_outline?(name, scope, attributes) do
    element?(name, scope, "outline") and
      not Enum.any?(attributes, fn {attr, _value} -> attribute?(attr, scope, "xmlUrl") end)
  end

  @doc "Requires outlines to be direct children of body or a category outline."
  @spec outline_allowed?(
          String.t(),
          NamespaceScope.t(),
          String.t() | nil,
          NamespaceScope.t() | nil,
          [{String.t(), String.t()}] | nil
        ) :: boolean()
  def outline_allowed?(name, scope, parent_name, parent_scope, parent_attributes) do
    element?(name, scope, "outline") and
      (element?(parent_name, parent_scope, "body") or
         category_outline?(parent_name, parent_scope, parent_attributes || []))
  end

  defp unprefixed?(name), do: not String.contains?(name, ":")
end
