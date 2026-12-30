defmodule FeedReader.OPML.ParseTest do
  use ExUnit.Case, async: false
  import FeedReader.OPML

  @xml ~s(<opml version="2.0"><head><title>Subs</title></head><body>) <>
         ~s(<outline text="News"><outline xmlUrl="u1"/></outline><outline xmlUrl="u2"/></body></opml>)

  test "collects local inputs with metadata, order, and no staging" do
    path = Path.join(System.tmp_dir!(), "opml-parse-#{System.unique_integer([:positive])}.xml")
    File.write!(path, @xml)
    staged = fn -> Path.wildcard(Path.join(System.tmp_dir!(), "feed_reader-parse*")) end
    before = staged.()
    assert {:ok, result} = parse_binary(@xml, chunk_size: 1)
    assert {result.root, result.head} == {%{"version" => "2.0"}, %{"title" => "Subs"}}
    assert result.head_info["opml"]["body"] == "" and result.private == %{}
    assert Enum.map(result.outlines, & &1["xmlUrl"]) == ["u1", "u2"]
    assert Enum.map(result.outlines, & &1["categories"]) == [["News"], []]
    assert parse_file(path, chunk_size: 1) == {:ok, result}
    assert parse_file(path) == {:ok, result}
    assert parse_stream(for(<<b <- @xml>>, do: <<b>>), chunk_size: 1) == {:ok, result}
    assert File.read!(path) == @xml and staged.() == before
    assert {:ok, empty} = parse_binary("<opml/>")
    assert {empty.root, empty.head, empty.outlines, empty.status} == {%{}, %{}, [], :complete}
    on_exit(fn -> File.rm(path) end)
  end

  test "recovers chunks and rejects malformed input, tails, and chunks" do
    assert {:error, %Saxy.ParseError{}} = parse_binary("<opml><body><outline xmlUrl='u'/><broken")
    xml = "<opml><body><outline xmlUrl='u'/></body></opml><broken"
    assert {:ok, %{outlines: [%{"xmlUrl" => "u"}]}} = parse_binary(xml)
    assert {:error, :invalid_binary} = parse_binary(123)
    assert {:error, :invalid_chunk} = parse_stream([@xml, 123])
    prefix = binary_part(@xml, 0, 20)
    assert {:error, :invalid_chunk} = parse_stream([prefix, 123], max_detection_bytes: 20)
    assert {:error, :unknown} = parse_binary("<opml/>", max_detection_bytes: 6)
    assert {:ok, _} = parse_binary("<opml/>", max_detection_bytes: 7)
    s = ~s(<?xml version="1.0" encoding="latin1"?><opml><head><title>\xE9</title></head></opml>)
    assert {:ok, latin} = parse_stream(for(<<b <- s>>, do: <<b>>), chunk_size: 1)
    assert latin.head == %{"title" => "é"}
    s = ~s(<?xml version="1.0" encoding="UTF-16"?><opml/>)
    assert {:error, %Saxy.ParseError{}} = parse_binary(s)
  end

  test "resumes chunks after the detection limit and handles stream end" do
    chunks = ["<opml>", "<body><outline xmlUrl='u'/>", "</body></opml>"]
    opts = [max_detection_bytes: 6]
    assert {:ok, %{outlines: [%{"xmlUrl" => "u"}]}} = parse_stream(chunks, opts)
    assert {:error, %Saxy.ParseError{}} = parse_stream(["<opml>", "<body>"], opts)
  end
end
