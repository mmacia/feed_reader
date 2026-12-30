defmodule FeedReader.Recovery.PrefixTest do
  use ExUnit.Case, async: true

  alias FeedReader.Recovery.Prefix
  alias FeedReader.TestSupport.RecoveryChunks

  test "removes a BOM and leading XML whitespace" do
    assert normalize([<<0xEF, 0xBB, 0xBF, 13, 10, 9, 32>>, "<rss/>"]) == "<rss/>"
  end

  test "normalizes a BOM and leading whitespace independently of chunk boundaries" do
    bom = <<0xEF, 0xBB, 0xBF>>

    assert RecoveryChunks.assert_chunk_independent(&Prefix.normalize/1, bom <> " \r\n\t<rss/>") ==
             "<rss/>"

    assert RecoveryChunks.assert_chunk_independent(&Prefix.normalize/1, " " <> bom <> "<rss/>") ==
             bom <> "<rss/>"
  end

  test "removes a BOM split across chunks" do
    assert normalize([<<0xEF>>, <<0xBB>>, <<0xBF>>, " \n", "<rss/>"]) == "<rss/>"
  end

  test "removes leading whitespace split across chunks" do
    assert normalize(["\r", "\n", "\t", " ", "<rss/>"]) == "<rss/>"
  end

  test "preserves content that does not have a removable prefix" do
    assert normalize(["<rss/>", "<tail/>"]) == "<rss/><tail/>"
  end

  test "returns an empty stream for empty or whitespace-only input" do
    assert normalize([]) == ""
    assert normalize([" ", "\n", "\r\t"]) == ""
  end

  defp normalize(chunks), do: chunks |> Prefix.normalize() |> Enum.join()
end
