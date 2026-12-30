defmodule FeedReader.OPML.DetectorTest do
  use ExUnit.Case, async: true

  alias FeedReader.OPML.Detector

  test "accepts complete namespace-less opml roots with prolog and BOM" do
    for prefix <- [
          "<opml>",
          "<opml version='2.0'>",
          "<opml/>",
          " \n\t<opml version='2.0'>",
          <<0xEF, 0xBB, 0xBF>> <> " <?xml version='1.0'?><opml>",
          "<?xml version='1.0' encoding='UTF-8'?> <opml>",
          "<!-- leading comment --><opml>",
          "<!DOCTYPE opml><opml>",
          "<opml xmlns=''>"
        ] do
      assert Detector.matches_prefix?(prefix), "expected match for #{inspect(prefix)}"
    end
  end

  test "rejects truncated tags and incomplete prologs" do
    for prefix <- [
          "",
          "<",
          "<op",
          "<opml",
          "<opml version='2.0'",
          "<?xml version='1.0'",
          "<!-- unfinished",
          "<!DOCTYPE opml",
          "text<opml>"
        ] do
      refute Detector.matches_prefix?(prefix), "expected no match for #{inspect(prefix)}"
    end
  end

  test "rejects nested lookalikes and non-OPML roots" do
    for prefix <- [
          "<container><opml/></container>",
          "<outline><opml/></outline>",
          "<rss version='2.0'><opml/></rss>",
          "<rss version='2.0'>",
          "<feed/>",
          "<OPML/>",
          "<opmlNotRoot/>",
          "<!-- <opml/> --><rss version='2.0'>"
        ] do
      refute Detector.matches_prefix?(prefix), "expected no match for #{inspect(prefix)}"
    end
  end

  test "requires a namespace-less root and rejects foreign namespaces" do
    for prefix <- [
          "<opml xmlns='http://opml.org/spec2'>",
          "<opml xmlns='urn:foreign'>",
          "<o:opml xmlns:o='urn:opml'/>",
          "<x:opml/>"
        ] do
      refute Detector.matches_prefix?(prefix), "expected no match for #{inspect(prefix)}"
    end

    assert Detector.matches_prefix?("<opml xmlns:x='urn:foreign' x:version='2.0'>")
    assert Detector.matches_prefix?("<opml><body>")
    refute Detector.matches_prefix?(:not_binary)
  end

  test "stays separate from feed detection while preserving the RSS collision" do
    opml = "<opml version='2.0'><body><outline text='Example'/></body></opml>"
    colliding = "<opml version='2.0'><!-- <rss version='2.0'> --></opml>"

    assert Detector.matches_prefix?(opml)
    assert FeedReader.detect_format(opml) == :unknown

    assert Detector.matches_prefix?(colliding)
    assert FeedReader.detect_format(colliding) == :rss
  end
end
