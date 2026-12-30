defmodule FeedReader.OPML.StreamResourceTest do
  use ExUnit.Case, async: true

  alias FeedReader.OPML

  test "parses raw file streams without moving their file handle between processes" do
    path = Path.join(System.tmp_dir!(), "opml-resource-#{System.unique_integer([:positive])}")
    xml = "<opml><body><outline xmlUrl='u'/></body></opml>"
    File.write!(path, xml)
    on_exit(fn -> File.rm(path) end)

    assert {:ok, %{outlines: [%{"xmlUrl" => "u"}]}} =
             OPML.parse_stream(File.stream!(path, 6, [:raw]), max_detection_bytes: 6)

    assert File.read!(path) == xml

    latin =
      ~s(<?xml version="1.0" encoding="latin1"?><opml><head><title>\xE9</title></head></opml>)

    File.write!(path, latin)

    assert {:ok, %{head: %{"title" => "é"}}} =
             OPML.parse_stream(File.stream!(path, 1, [:raw]), max_detection_bytes: 48)

    assert File.read!(path) == latin
  end

  test "closes the original source exactly once after success or invalid detection" do
    for {chunks, limit, expected} <- [
          {["<opml/>"], 100, :ok},
          {["<opml/>", "unused"], 7, :ok},
          {["<opml><body/>", "</opml>", "unused"], 6, :ok},
          {["<opml>", "<body/>", "</opml>", "unused"], 6, :ok},
          {["<rss/>", "unused"], 6, :unknown}
        ] do
      input = resource(chunks)
      result = OPML.parse_stream(input, max_detection_bytes: limit)
      assert if(expected == :ok, do: match?({:ok, _}, result), else: result == {:error, expected})
      assert_received {:opened, owner}
      assert_received {:closed, ^owner}
      refute_received {:closed, _}
      refute_received {:chunk, "unused"}
    end
  end

  test "closes the source on invalid chunks, malformed XML and limits" do
    cases = [
      {["<op", :invalid], [], :invalid_chunk},
      {["<opml>", :invalid], [max_detection_bytes: 6], :invalid_chunk},
      {["<opml>", "<body></opml>", "unused"], [max_detection_bytes: 6], :parse_error},
      {["<opml/>", "unused"], [max_detection_bytes: 7, max_queue_bytes: 0], :queue_limit},
      {["<opml>", "unused"], [max_detection_bytes: 6, max_feed_metadata_bytes: 0],
       :metadata_limit},
      {["<opml>", "<!--unfinished", "unused"],
       [max_detection_bytes: 6, max_recovery_buffer_bytes: 2], :recovery_limit}
    ]

    for {chunks, opts, expected} <- cases do
      result = OPML.parse_stream(resource(chunks), opts)

      case expected do
        :invalid_chunk ->
          assert result == {:error, :invalid_chunk}

        :parse_error ->
          assert match?({:error, %Saxy.ParseError{}}, result)

        :queue_limit ->
          assert result == {:error, {:resource_limit, :max_queue_bytes, 0}}

        :metadata_limit ->
          assert result == {:error, {:resource_limit, :max_feed_metadata_bytes, 0}}

        :recovery_limit ->
          assert result == {:error, {:resource_limit, :max_recovery_buffer_bytes, 2}}
      end

      assert_received {:opened, owner}
      assert_received {:closed, ^owner}
      refute_received {:closed, _}
    end
  end

  @tag :capture_log
  test "closes the source once when a resumed enumerable raises" do
    assert {:error, {%RuntimeError{message: "read failed"}, _stack}} =
             OPML.parse_stream(resource(["<opml>", :raise]), max_detection_bytes: 6)

    assert_received {:opened, owner}
    assert_received {:closed, ^owner}
    refute_received {:closed, _}
  end

  defp resource(chunks) do
    caller = self()

    Stream.resource(
      fn ->
        send(caller, {:opened, self()})
        chunks
      end,
      fn
        [] ->
          {:halt, []}

        [:raise | _rest] ->
          raise "read failed"

        [chunk | rest] ->
          send(caller, {:chunk, chunk})
          {[chunk], rest}
      end,
      fn _ -> send(caller, {:closed, self()}) end
    )
  end
end
