defmodule FeedReader.OPML.MetadataTest do
  use ExUnit.Case, async: true

  alias FeedReader.OPML.Metadata
  alias FeedReader.XML.ChildAccumulator

  defp children(pairs) do
    Enum.reduce(pairs, ChildAccumulator.new(), fn {name, value}, acc ->
      ChildAccumulator.add(acc, name, value)
    end)
  end

  test "builds simple, attributed, empty, and mixed values" do
    assert Metadata.value(%{}, children([]), "  hello \n") == "hello"
    assert Metadata.value(%{"version" => "2.0"}, children([]), " ") == %{"version" => "2.0"}

    assert Metadata.value(%{"a" => "1"}, children([{"title", "News"}]), " Body ") ==
             %{"a" => "1", "title" => "News", "_text" => "Body"}

    assert Metadata.value(%{}, children([]), " \n ") == ""
  end

  test "keeps repeated children as ordered lists" do
    acc = children([{"title", "First"}, {"category", "News"}, {"title", "Second"}])
    assert Metadata.value(%{}, acc, "") == %{"title" => ["First", "Second"], "category" => "News"}
  end

  test "preserves attribute, child, and _text collisions in a wrapper" do
    assert Metadata.value(%{"same" => "attr"}, children([{"same", "child"}]), "text") == %{
             "_attributes" => %{"same" => "attr"},
             "_children" => %{"same" => "child"},
             "_text" => "text"
           }

    assert Metadata.value(%{"_text" => "attr"}, children([]), "text") == %{
             "_attributes" => %{"_text" => "attr"},
             "_children" => %{},
             "_text" => "text"
           }

    assert Metadata.value(%{}, children([{"_text", "child"}]), "text") == %{
             "_attributes" => %{},
             "_children" => %{"_text" => "child"},
             "_text" => "text"
           }
  end

  test "projects first head and wraps text-only heads" do
    first_head = Metadata.value(%{}, children([]), "  Export  ")
    second_head = Metadata.value(%{}, children([]), "Second")
    root_acc = children([{"head", first_head}, {"head", second_head}, {"body", %{}}])
    root = Metadata.value(%{}, root_acc, "")

    assert root["head"] == ["Export", "Second"]
    assert Metadata.head(root) == %{"_text" => "Export"}

    assert Metadata.head(%{"head" => [%{"title" => "First"}, %{"title" => "Second"}]}) ==
             %{"title" => "First"}

    assert Metadata.head(%{"head" => ""}) == %{}
    assert Metadata.head(%{}) == %{}
  end
end
