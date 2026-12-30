defmodule FeedReader.OPML.OptionsTest do
  use ExUnit.Case, async: false
  import FeedReader.OPML.Options, only: [resolve: 1]
  alias FeedReader.{Fetch, OPML}

  setup do
    previous = Application.fetch_env(:feed_reader, :options)

    on_exit(fn ->
      case previous do
        {:ok, options} -> Application.put_env(:feed_reader, :options, options)
        :error -> Application.delete_env(:feed_reader, :options)
      end
    end)
  end

  test "resolves defaults and resource fallbacks" do
    assert {:ok, opts} = resolve([])
    assert opts[:chunk_size] == 65_536
    assert opts[:max_recovery_buffer_bytes] == 4_194_304
    assert opts[:max_xml_events] == 1_000_000
    assert {:ok, opts} = resolve(chunk_size: 1024, max_xml_depth: -1)
    assert {opts[:chunk_size], opts[:max_xml_depth]} == {1024, 256}
    assert {:ok, opts} = resolve(max_detection_bytes: 0, max_queue_bytes: 0)
    assert {opts[:max_detection_bytes], opts[:max_queue_bytes]} == {0, 0}
    assert {:ok, opts} = resolve(max_item_bytes: :bad)
    assert opts[:max_item_bytes] == 4_194_304
    assert {:error, {:invalid_option, :chunk_size}} = resolve(chunk_size: 0)
  end

  test "ignores feed-only defaults and configured options" do
    config = [format: :rss, max_items: 1, item_filter: fn _ -> false end, replayable: true]
    config = config ++ [chunk_size: 2048]
    Application.put_env(:feed_reader, :options, config)
    assert {:ok, opts} = resolve([])
    assert opts[:chunk_size] == 2048
    assert {opts[:format], opts[:max_items], opts[:replayable]} == {nil, nil, nil}
    refute Keyword.has_key?(opts, :item_filter)
  end

  test "defines OPML result, remote result, and session structs" do
    fetch = %Fetch{status: 200}
    result = %OPML.Result{root: %{"version" => "2.0"}, status: :halted}
    assert %OPML.Result{head: %{}, head_info: %{}, outlines: [], private: %{}} = result
    remote = %OPML.RemoteResult{status: :complete, fetch: fetch}
    fields = [:root, :head, :head_info, :outlines, :private, :status, :fetch]
    assert Enum.sort(Map.keys(Map.from_struct(remote))) == Enum.sort(fields)
    assert remote.fetch == fetch
    session = %OPML.Session{events: [], fetch: nil, resource: nil}
    assert {session.events, session.fetch, session.resource} == {[], nil, nil}
  end
end
