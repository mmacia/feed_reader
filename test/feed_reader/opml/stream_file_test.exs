defmodule FeedReader.OPML.StreamFileTest do
  use ExUnit.Case, async: true

  alias FeedReader.OPML

  test "emits metadata, outlines, and completion in document order without changing the file" do
    xml =
      ~s(<opml version="2.0"><head><title>Subs</title></head><body>) <>
        ~s(<outline text="News"><outline xmlUrl="u1" text="One"/></outline>) <>
        ~s(<outline xmlUrl="u2"/></body></opml>)

    path = write_temp(xml)

    assert {:ok, %OPML.Session{events: events, fetch: nil, resource: nil}} =
             OPML.stream_file(path)

    assert [
             {:opml, %{root: %{"version" => "2.0"}, head: %{"title" => "Subs"}}},
             {:outline, %{"xmlUrl" => "u1", "text" => "One", "categories" => ["News"]}},
             {:outline, %{"xmlUrl" => "u2", "categories" => []}},
             {:complete, %{root: %{"version" => "2.0"}, status: :complete} = complete}
           ] = Enum.to_list(events)

    assert complete.head == %{"title" => "Subs"} and complete.head_info["opml"]["body"] == ""
    assert File.read!(path) == xml
  end

  test "handles empty documents and ignores trailing XML after root close" do
    assert [{:opml, %{root: %{}, head: %{}}}, {:complete, %{status: :complete}}] =
             events("<opml/>")

    assert [{:opml, _}, {:outline, %{"xmlUrl" => "u"}}, {:complete, _}] =
             events("<opml><body><outline xmlUrl='u'/></body></opml><broken")
  end

  test "validates paths and options before creating a session" do
    assert {:error, :invalid_path} = OPML.stream_file(123)
    assert {:error, :enoent} = OPML.stream_file("/missing/opml")
    assert {:error, :not_a_file} = OPML.stream_file(System.tmp_dir!())

    assert {:error, {:invalid_option, :chunk_size}} =
             OPML.stream_file(write_temp("<opml/>"), chunk_size: 0)

    assert {:error, :unknown} = OPML.stream_file(write_temp("<rss/>"))
    assert {:error, :unknown} = OPML.stream_file(write_temp("<opml/>"), max_detection_bytes: 0)
  end

  test "recovers BOM, entities, and Latin-1 across chunk sizes" do
    latin =
      ~s(<?xml version="1.0" encoding="ISO-8859-1"?><opml><head><title>caf) <>
        <<0xE9>> <> "</title></head></opml>"

    assert [{:opml, %{head: %{"title" => "café"}}}, _] = events(latin, chunk_size: 1)

    xml = "\uFEFF \n<?xml version='1.0'?><!-- c --><opml><head><title>A & B</title></head></opml>"
    assert [{:opml, %{head: %{"title" => "A & B"}}}, _] = events(xml, chunk_size: 1)
  end

  test "emits terminal parse errors for malformed XML and unsupported encodings" do
    assert [{:error, %Saxy.ParseError{}}] = events("<opml><head></opml>")

    assert [{:error, %Saxy.ParseError{}}] =
             events(~s(<?xml version="1.0" encoding="UTF-16"?><opml/>))
  end

  test "propagates resource limits and stops early without touching the file" do
    path = write_temp("<opml><body><outline xmlUrl='u'/></body></opml>")

    assert [{:error, {:resource_limit, :max_feed_metadata_bytes, 0}}] =
             events_file(path, max_feed_metadata_bytes: 0)

    assert {:ok, %{events: events}} = OPML.stream_file(path)
    assert [{:opml, _}] = events |> Stream.take(1) |> Enum.to_list()
    assert File.read!(path) == "<opml><body><outline xmlUrl='u'/></body></opml>"
  end

  defp events(xml, opts \\ []), do: events_file(write_temp(xml), opts)

  defp events_file(path, opts) do
    assert {:ok, %OPML.Session{events: events}} = OPML.stream_file(path, opts)
    Enum.to_list(events)
  end

  defp write_temp(content) do
    path = Path.join(System.tmp_dir!(), "opml-stream-#{System.unique_integer([:positive])}.xml")
    File.write!(path, content)
    on_exit(fn -> File.rm(path) end)
    path
  end
end
