defmodule FeedReader.OPML.ValidationTest do
  use ExUnit.Case, async: true

  alias FeedReader.OPML

  test "validates bounded root signatures without claiming full XML validity" do
    assert OPML.validate("<opml version='2.0'>")
    assert OPML.validate(<<0xEF, 0xBB, 0xBF>> <> " \n<?xml version='1.0'?><!-- c --><opml>")
    assert OPML.validate("<opml><body><unclosed")

    for bad <- ["<opml", "<container><opml/></container>", "<rss version='2.0'>", :bad, nil] do
      refute OPML.validate(bad)
    end

    assert OPML.validate("<opml/>", max_detection_bytes: 7)
    refute OPML.validate("<opml/>", max_detection_bytes: 6)

    for bad <- [0, -1, "64", nil, :all] do
      refute OPML.validate("<opml/>", max_detection_bytes: bad)
    end
  end

  test "validates files with bounded reads and reports path errors" do
    dir = Path.join(System.tmp_dir!(), "opml-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    path = Path.join(dir, "list.opml")
    File.write!(path, <<0xEF, 0xBB, 0xBF>> <> "<?xml version='1.0'?><opml version='2.0'>")
    assert OPML.validate_file(path)
    refute OPML.validate_file(path, max_detection_bytes: 10)

    for bad <- [Path.join(dir, "missing.opml"), dir, :bad] do
      refute OPML.validate_file(bad)
    end
  end

  test "validates split stream chunks while bounding oversized chunks and consumption" do
    assert OPML.validate_stream(["<op", "ml version=", "'2.0'>"])
    assert OPML.validate_stream(["<?xml version='1.0'?>", "<opml>"])
    parent = self()

    stream =
      Stream.map(["<opml>", "<body>"], fn chunk ->
        send(parent, {:chunk, chunk})
        chunk
      end)

    assert OPML.validate_stream(stream, max_detection_bytes: 6)
    assert_received {:chunk, "<opml>"}
    refute_received {:chunk, "<body>"}

    assert OPML.validate_stream(["<opml>" <> String.duplicate("x", 1_000)],
             max_detection_bytes: 6
           )
  end

  test "rejects invalid chunks, non-enumerables, and disabled detection" do
    for bad <- [["<op", :invalid, "ml>"], [:invalid], ["<opml>", :invalid], nil, "<opml/>"] do
      refute OPML.validate_stream(bad)
    end

    parent = self()

    stream =
      Stream.map(["<opml/>"], fn chunk ->
        send(parent, {:chunk, chunk})
        chunk
      end)

    refute OPML.validate_stream(stream, max_detection_bytes: 0)
    refute_received {:chunk, _chunk}
  end
end
