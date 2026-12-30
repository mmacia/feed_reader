defmodule FeedReader.OPML.MatcherTest do
  use ExUnit.Case, async: true

  alias FeedReader.OPML.Matcher
  alias FeedReader.XML.NamespaceScope

  defp scope(attributes \\ []) do
    NamespaceScope.new() |> NamespaceScope.enter(attributes)
  end

  test "matches only namespace-less structural elements" do
    for {name, local} <- [
          {"opml", "opml"},
          {"head", "head"},
          {"body", "body"},
          {"outline", "outline"}
        ] do
      assert Matcher.element?(name, scope(), local)
      assert Matcher.element?(name, scope([{"xmlns", ""}]), local)
      refute Matcher.element?(name, scope([{"xmlns", "urn:foreign"}]), local)
      refute Matcher.element?(name, scope([{"xmlns", "http://opml.org/spec2"}]), local)
    end

    refute Matcher.element?("Outline", scope(), "outline")
    refute Matcher.element?("x:outline", scope([{"xmlns:x", "urn:x"}]), "outline")
    refute Matcher.element?("x:outline", scope(), "outline")
    refute Matcher.element?(nil, scope(), "outline")
  end

  test "matches unprefixed core attributes and rejects prefixed ones" do
    for name <- ~w(xmlUrl type text title) do
      assert Matcher.core_attribute?(name, scope())
      assert Matcher.core_attribute?(name, scope([{"xmlns", "urn:foreign"}]))
    end

    refute Matcher.core_attribute?("version", scope())
    refute Matcher.core_attribute?("x:xmlUrl", scope([{"xmlns:x", "urn:x"}]))
    refute Matcher.core_attribute?("x:xmlUrl", scope())
    assert Matcher.attribute?("htmlUrl", scope([{"xmlns", "urn:foreign"}]), "htmlUrl")
    refute Matcher.attribute?(nil, scope(), "xmlUrl")
    refute Matcher.attribute?("xmlUrl", nil, "xmlUrl")
    refute Matcher.attribute?("xmlUrl", scope(), nil)
  end

  test "classifies category outlines and ignores prefixed xmlUrl attributes" do
    assert Matcher.category_outline?("outline", scope(), [])
    refute Matcher.category_outline?("outline", scope(), [{"xmlUrl", "x"}])
    assert Matcher.category_outline?("outline", scope(), [{"x:xmlUrl", "x"}])

    assert Matcher.category_outline?("outline", scope([{"xmlns:x", "urn:x"}]), [{"x:xmlUrl", "x"}])

    refute Matcher.category_outline?("head", scope(), [])
  end

  test "requires outlines to be direct children of body or a category outline" do
    body = scope()
    category = scope([{"text", "News"}])
    feed = scope([{"xmlUrl", "https://example.com/feed.xml"}])

    assert Matcher.outline_allowed?("outline", scope(), "body", body, [])
    assert Matcher.outline_allowed?("outline", scope(), "outline", category, [{"text", "News"}])
    assert Matcher.outline_allowed?("outline", scope(), "outline", scope(), [])

    refute Matcher.outline_allowed?("outline", scope(), "outline", feed, [{"xmlUrl", "x"}])
    refute Matcher.outline_allowed?("outline", scope(), "head", body, [])
    refute Matcher.outline_allowed?("outline", scope(), "opml", body, [])
    refute Matcher.outline_allowed?("outline", scope(), nil, nil, nil)
    refute Matcher.outline_allowed?("outline", scope(), "body", scope([{"xmlns", "urn:f"}]), [])
    refute Matcher.outline_allowed?("outline", scope([{"xmlns", "urn:f"}]), "body", body, [])

    refute Matcher.outline_allowed?(
             "outline",
             scope(),
             "outline",
             scope([{"xmlns", "urn:f"}]),
             []
           )

    refute Matcher.outline_allowed?("x:outline", scope([{"xmlns:x", "urn:x"}]), "body", body, [])
  end
end
