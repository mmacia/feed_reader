defmodule FeedReader.Recovery.BufferLimitTest do
  use ExUnit.Case, async: true

  alias FeedReader.Recovery
  alias FeedReader.Recovery.{Attributes, BufferLimitError, Encoding, Entities}

  test "bounds pending declarations, entities, and markup at exact boundaries" do
    cases = [
      {&Encoding.normalize_declaration(&1, :latin1, &2), ["<?xml", "?>"], "<?xml?>"},
      {&Entities.normalize(&1, &2), ["&abc", ";"], "&amp;abc;"},
      {&Attributes.normalize(&1, &2), ["<abcd", "/>"], "<abcd/>"},
      {&Attributes.normalize(&1, &2), ["<!--abcd", "-->"], "<!--abcd-->"},
      {&Attributes.normalize(&1, &2), ["<![CDATA[abcd", "]]>"], "<![CDATA[abcd]]>"}
    ]

    for {run, chunks, expected} <- cases do
      limit = byte_size(hd(chunks))
      assert run.(chunks, max_recovery_buffer_bytes: limit) |> Enum.join() == expected

      error =
        assert_raise BufferLimitError, fn ->
          run.(chunks, max_recovery_buffer_bytes: limit - 1) |> Enum.to_list()
        end

      assert error.reason == {:resource_limit, :max_recovery_buffer_bytes, limit - 1}
    end
  end

  test "zero rejects pending bytes and absent limit stays unlimited" do
    opts = [max_recovery_buffer_bytes: 0]
    assert ["<rss/>"] |> Recovery.normalize(:utf8, opts) |> Enum.join() == "<rss/>"
    pending = "<root attr=\"" <> String.duplicate("x", 10_000)
    assert [pending, "/>"] |> Attributes.normalize() |> Enum.join() == pending <> "/>"

    assert_raise BufferLimitError, fn ->
      ["<rss"] |> Recovery.normalize(:utf8, opts) |> Enum.to_list()
    end
  end

  test "parser surfaces oversized recovery markup as a limit event without crashing" do
    limit = 8
    xml = "<rss><!--" <> String.duplicate("x", 50)
    path = Path.join(System.tmp_dir!(), "recovery-#{System.unique_integer([:positive])}.xml")
    File.write!(path, xml)
    on_exit(fn -> File.rm(path) end)
    opts = [format: :rss, max_recovery_buffer_bytes: limit]
    error = {:resource_limit, :max_recovery_buffer_bytes, limit}

    assert {:ok, %{events: events}} = FeedReader.stream_file(path, opts)
    assert [{:error, ^error}] = Enum.to_list(events)
    assert {:error, ^error} = FeedReader.parse_binary(xml, opts)

    assert {:ok, %{feed: %{title: "Example"}}} =
             FeedReader.parse_binary("<rss><channel><title>Example</title></channel></rss>", opts)
  end
end
