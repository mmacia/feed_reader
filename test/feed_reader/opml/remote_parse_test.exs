defmodule FeedReader.OPML.RemoteParseTest do
  use ExUnit.Case, async: false
  import FeedReader.OPML, only: [fetch_and_parse: 1, fetch_and_parse: 2]
  alias FeedReader.OPML.RemoteResult

  @client FeedReader.TestSupport.TransportClient
  @final_url "https://example.com/final.xml"
  @xml ~s(<opml version="2.0"><head><title>Subs</title></head><body>) <>
         ~s(<outline text="News"><outline xmlUrl="u1"/></outline><outline xmlUrl="u2"/></body></opml>)

  test "collects remote OPML with fetch metadata and removes the file" do
    before = download_files()
    assert {:ok, %RemoteResult{} = result} = request(@xml)
    assert {result.root, result.head} == {%{"version" => "2.0"}, %{"title" => "Subs"}}
    assert result.head_info["opml"]["body"] == "" and result.private == %{}
    assert Enum.map(result.outlines, & &1["xmlUrl"]) == ["u1", "u2"]
    assert Enum.map(result.outlines, & &1["categories"]) == [["News"], []]
    assert result.status == :complete
    assert result.fetch.final_url == @final_url and result.fetch.etag == "\"v1\""
    assert result.fetch.status == 200 and result.fetch.checksum == checksum(@xml)
    assert download_files() == before
  end

  test "returns unchanged outcomes and preserves transport errors" do
    before = download_files()
    opts = [response: response([], [], 304), previous_etag: "\"v1\"", http_options: [x: 1]]
    assert {:ok, :not_modified} = request("", opts)
    assert_received {:transport_request_options, options}
    assert options[:previous_etag] == "\"v1\"" and options[:http_options] == [x: 1]
    assert {:ok, :not_changed} = request(@xml, previous_checksum: checksum(@xml))
    assert {:error, :offline} = request(@xml, request_result: {:error, :offline})
    assert {:error, {:http_status, 500}} = request(@xml, response: response([], [], 500))
    assert {:error, :invalid_url} = fetch_and_parse(:invalid)
    assert download_files() == before
  end

  test "cleans owned downloads on parse, limit, and invalid format errors" do
    before = download_files()
    assert {:error, :unknown} = request("<unknown/>")
    assert {:error, %Saxy.ParseError{}} = request("<opml><head></opml>")

    assert {:error, {:resource_limit, :max_feed_metadata_bytes, 0}} =
             request(@xml, max_feed_metadata_bytes: 0)

    assert {:error, {:resource_limit, :max_decoded_bytes, 2}} =
             request(@xml, max_decoded_bytes: 2)

    assert {:error, {:invalid_option, :chunk_size}} = request(@xml, chunk_size: 0)
    assert download_files() == before
  end

  test "ignores keep_file and replayable options" do
    before = download_files()

    assert {:ok, %RemoteResult{status: :complete}} =
             request(@xml, keep_file: true, replayable: true)

    assert download_files() == before
  end

  defp request(xml, opts \\ []) do
    response = Keyword.get(opts, :response, response([xml], [{"ETag", "\"v1\""}]))
    opts = Keyword.delete(opts, :response)
    transport = [http_client: @client, response: response, test_pid: self()]
    fetch_and_parse("https://example.com/feed.xml", transport ++ opts)
  end

  defp response(body, headers, status \\ 200) do
    %{status: status, headers: headers, final_url: @final_url, body: body}
  end

  defp checksum(xml), do: Base.encode16(:crypto.hash(:md5, xml), case: :lower)

  defp download_files do
    Path.join(System.tmp_dir!(), "feed_reader-download-*.xml") |> Path.wildcard()
  end
end
