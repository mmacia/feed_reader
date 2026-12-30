defmodule FeedReader.OPML.RemoteStreamTest do
  use ExUnit.Case, async: false
  import FeedReader.OPML, only: [close: 1, stream: 1, stream: 2]
  alias FeedReader.OPML.Session

  @client FeedReader.TestSupport.TransportClient
  @final_url "https://example.com/final.xml"
  @xml ~s(<opml version="2.0"><head><title>Subs</title></head><body>) <>
         ~s(<outline text="News"><outline xmlUrl="u1"/></outline></body></opml>)

  test "streams remote OPML with fetch metadata and removes the file after completion" do
    assert {:ok, %Session{} = session} = request(@xml)
    %Session{fetch: fetch, events: events, resource: %{path: path}} = session
    assert fetch.final_url == @final_url
    assert fetch.etag == "\"v1\"" and fetch.status == 200
    assert fetch.checksum == checksum(@xml)
    assert File.exists?(path)
    assert [{:opml, opml}, {:outline, outline}, {:complete, complete}] = Enum.to_list(events)
    assert {opml.root, opml.head} == {%{"version" => "2.0"}, %{"title" => "Subs"}}
    assert outline == %{"xmlUrl" => "u1", "categories" => ["News"]}
    assert complete.status == :complete
    refute File.exists?(path)
  end

  test "removes the owned file on early stop and explicit idempotent close" do
    assert {:ok, %Session{events: events, resource: %{path: path}}} = request(@xml)
    assert [{:opml, _}] = events |> Stream.take(1) |> Enum.to_list()
    refute File.exists?(path)
    assert {:ok, %Session{resource: %{path: path2}} = session} = request(@xml)
    assert close(session) == :ok
    assert close(session) == :ok
    refute File.exists?(path2)
    assert close(%Session{}) == :ok
  end

  test "returns unchanged outcomes and forwards transport options" do
    opts = [response: response([], [], 304), previous_etag: "\"v1\"", http_options: [x: 1]]
    assert {:ok, :not_modified} = request("", opts)
    assert_received {:transport_request_options, options}
    assert options[:previous_etag] == "\"v1\"" and options[:http_options] == [x: 1]
    assert {:ok, :not_changed} = request(@xml, previous_checksum: checksum(@xml))
  end

  test "propagates transport errors, status mappings, invalid URLs, and download limits" do
    before = download_files()
    assert {:error, :invalid_url} = stream(:invalid)
    assert {:error, :offline} = request(@xml, request_result: {:error, :offline})
    assert {:error, {:http_status, 404}} = request(@xml, response: response([], [], 404))

    assert {:error, {:resource_limit, :max_decoded_bytes, 2}} =
             request(@xml, max_decoded_bytes: 2)

    assert {:error, {:resource_limit, :max_temp_bytes, 2}} = request(@xml, max_temp_bytes: 2)
    assert {:error, {:invalid_option, :chunk_size}} = request(@xml, chunk_size: 0)
    assert download_files() == before
  end

  test "cleans downloads on errors and ignores replayable" do
    before = download_files()
    assert {:error, :unknown} = request("<unknown/>")
    assert download_files() == before
    assert {:ok, session} = request("<opml><head></opml>")
    %Session{events: events, resource: %{path: path}} = session
    assert [{:error, %Saxy.ParseError{}}] = Enum.to_list(events)
    refute File.exists?(path)
    assert {:ok, session2} = request(@xml, replayable: true)
    %Session{events: events2, resource: %{path: path2}} = session2
    assert {:complete, _} = events2 |> Enum.to_list() |> List.last()
    refute File.exists?(path2)
    assert download_files() == before
  end

  defp request(xml, opts \\ []) do
    response = Keyword.get(opts, :response, response([xml], [{"ETag", "\"v1\""}]))
    opts = Keyword.delete(opts, :response)
    transport = [http_client: @client, response: response, test_pid: self()]
    stream("https://example.com/feed.xml", transport ++ opts)
  end

  defp response(body, headers, status \\ 200) do
    %{status: status, headers: headers, final_url: @final_url, body: body}
  end

  defp checksum(xml), do: Base.encode16(:crypto.hash(:md5, xml), case: :lower)

  defp download_files do
    Path.join(System.tmp_dir!(), "feed_reader-download-*.xml") |> Path.wildcard()
  end
end
