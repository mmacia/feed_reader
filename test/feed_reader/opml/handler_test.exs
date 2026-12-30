defmodule FeedReader.OPML.HandlerTest do
  use ExUnit.Case, async: true
  alias FeedReader.OPML.Handler
  alias FeedReader.XML.Runner

  defp parse(xml, opts \\ []) do
    Process.delete(:events)
    sink = fn event -> Process.put(:events, [event | Process.get(:events, [])]) end
    result = Saxy.parse_string(xml, Handler, Handler.new(sink, opts))
    {result, Enum.reverse(Process.get(:events, []))}
  end

  test "parses empty OPML and emits metadata before completion" do
    assert {{:halt, s, ""}, [metadata, completion]} = parse("<opml version='2.0'/>")
    assert s.root_closed and s.root == %{"version" => "2.0"}
    assert s.head_info == %{"opml" => %{"version" => "2.0"}}
    assert metadata == {:opml, %{root: s.root, head: %{}}}
    assert {:complete, fields} = completion
    assert fields == %{root: s.root, head: %{}, head_info: s.head_info, status: :complete}
  end

  test "builds head metadata, body content, root collisions, and text-only heads" do
    xml = "<opml v='2' head='a'><head><t a='1'>N</t></head><body><n>B</n><outline/></body></opml>"
    assert {{:halt, s, ""}, [_, {:complete, complete}]} = parse(xml)
    root = s.head_info["opml"]
    assert s.root == %{"v" => "2", "head" => "a"}
    assert root["v"] == "2" and complete.head["t"] == %{"a" => "1", "_text" => "N"}
    assert root["body"] == %{"n" => "B"}
    assert {{:halt, s, ""}, [_, {:complete, c}]} = parse("<opml><head> Export </head></opml>")
    assert s.head_info["opml"]["head"] == "Export" and c.head == %{"_text" => "Export"}
  end

  test "keeps repeated heads ordered and misplaced heads out of the projection" do
    xml = "<opml><head><title>One</title></head><head><title>Two</title></head></opml>"
    assert {{:halt, state, ""}, [_, {:complete, c}]} = parse(xml)
    assert length(state.head_info["opml"]["head"]) == 2 and c.head == %{"title" => "One"}
    xml = "<opml><body><head><title>No</title></head></body></opml>"
    assert {{:halt, state, ""}, [_, {:complete, c}]} = parse(xml)
    assert c.head == %{} and state.head_info["opml"]["body"]["head"] == %{"title" => "No"}
  end

  test "retains the initial metadata snapshot and reports a later head at completion" do
    xml =
      "<opml><body><outline xmlUrl='a'/><outline xmlUrl='b'/></body>" <>
        "<head><title>Late</title></head></opml>"

    assert {{:halt, _, ""}, [{:opml, metadata}, {:outline, _}, {:outline, _}, {:complete, final}]} =
             parse(xml)

    assert metadata.head == %{}
    assert final.head == %{"title" => "Late"}
    assert final.head_info["opml"]["head"] == %{"title" => "Late"}
  end

  test "emits feed outlines with category paths and explicit categories" do
    xml =
      "<opml><head><title>T</title></head><body>" <>
        "<outline text='News'><junk/>" <>
        "<outline title='Tech'><outline xmlUrl='u1' type='rss'/>" <>
        "<outline xmlUrl='u2' categories='explicit'/></outline>" <>
        "<outline text='World'><outline xmlUrl=''/></outline></outline>" <>
        "<outline text='Empty'/>" <>
        "<outline text='Sibling'><outline><outline xmlUrl='u3'/></outline></outline>" <>
        "</body></opml>"

    assert {{:halt, s, ""}, [opml, o1, o2, o3, o4, {:complete, c}]} = parse(xml)
    assert opml == {:opml, %{root: %{}, head: %{"title" => "T"}}}

    assert o1 ==
             {:outline, %{"xmlUrl" => "u1", "type" => "rss", "categories" => ["News", "Tech"]}}

    assert o2 == {:outline, %{"xmlUrl" => "u2", "categories" => "explicit"}}
    assert o3 == {:outline, %{"xmlUrl" => "", "categories" => ["News", "World"]}}
    assert o4 == {:outline, %{"xmlUrl" => "u3", "categories" => ["Sibling"]}}
    assert s.head_info["opml"]["body"] == "" and c.status == :complete
  end

  test "emits 30 outlines in document order and ignores nested feed children" do
    feeds = Enum.map_join(1..30, "", &"<outline xmlUrl='u#{&1}'/>")
    xml = "<opml version='1.0'><head><title>T</title></head><body>" <> feeds <> "</body></opml>"
    assert {{:halt, s, ""}, [metadata | events]} = parse(xml)
    assert metadata == {:opml, %{root: %{"version" => "1.0"}, head: %{"title" => "T"}}}
    assert {:complete, %{root: %{"version" => "1.0"}, status: :complete}} = List.last(events)
    urls = events |> Enum.drop(-1) |> Enum.map(fn {:outline, o} -> o["xmlUrl"] end)
    assert urls == Enum.map(1..30, &"u#{&1}") and s.root_closed

    xml =
      "<opml><body><outline xmlUrl='feed'><outline xmlUrl='nested'/><x/></outline>" <>
        "<outline xmlUrl='next'/></body></opml>"

    assert {{:halt, _, ""},
            [
              _,
              {:outline, %{"xmlUrl" => "feed"}},
              {:outline, %{"xmlUrl" => "next"}},
              {:complete, _}
            ]} = parse(xml)
  end

  test "rejects malformed roots and ignores trailing content" do
    for xml <- ["<rss/>", "<opml xmlns='urn:x'/>", "<x:opml/>"] do
      assert {{:ok, %{error: :invalid_root} = error_state}, []} = parse(xml)
      assert {:stop, ^error_state} = Handler.handle_event(:characters, "x", error_state)
    end

    assert {{:error, %Saxy.ParseError{}}, []} = parse("<opml><head></opml>")
    xml = "<opml><m><n/></m>text<body><outline>t<x/></outline></body></opml>"
    assert {{:halt, ignored, ""}, [_, {:complete, c}]} = parse(xml)
    assert c.head == %{} and ignored.head_info["opml"]["body"] == ""
    new = Handler.new(fn _ -> :ok end)
    assert {:stop, %{error: :invalid_sax_event}} = Handler.handle_event(:end_element, "x", new)
    assert {{:halt, state, _rest}, [_, _]} = parse("<opml/><broken")
    assert state.root_closed
  end

  test "enforces shared SAX, metadata, and item limits with exact boundaries" do
    cases = [
      {[max_xml_events: 2], "<opml/>", :max_xml_events},
      {[max_xml_depth: 1], "<opml><body/></opml>", :max_xml_depth},
      {[max_attributes_per_element: 0], "<opml a='1'/>", :max_attributes_per_element},
      {[max_attribute_bytes: 1], "<opml a='1'/>", :max_attribute_bytes},
      {[max_feed_metadata_bytes: 7], "<opml/>", :max_feed_metadata_bytes},
      {[max_item_bytes: 0], "<opml><body><outline xmlUrl='u'/></body></opml>", :max_item_bytes}
    ]

    for {opts, xml, key} <- cases do
      assert {{:ok, %{error: {:resource_limit, ^key, _}} = state}, []} = parse(xml, opts)
      assert {:stop, ^state} = Handler.handle_event(:characters, "x", state)
    end

    exact = [
      {[max_xml_events: 3], "<opml/>"},
      {[max_xml_depth: 1], "<opml/>"},
      {[max_attribute_bytes: 2], "<opml a='1'/>"},
      {[max_feed_metadata_bytes: 8], "<opml/>"}
    ]

    for {opts, xml} <- exact, do: assert({{:halt, _, ""}, [_, _]} = parse(xml, opts))

    assert {{:ok, %{error: {:resource_limit, :max_xml_events, 0}}}, []} =
             parse("<opml/>", max_xml_events: 0)

    assert {{:ok, %{error: {:resource_limit, :max_feed_metadata_bytes, 4}}}, []} =
             parse("<opml>x</opml>", max_feed_metadata_bytes: 4)
  end

  test "charges categories to metadata and each feed subtree to a fresh item budget" do
    category = "<opml><body><outline text='cat'><outline xmlUrl='u'/></outline></body></opml>"
    wide = "<opml><body>" <> String.duplicate("<outline text='cat'/>", 10) <> "</body></opml>"
    nested = "<opml><body><outline xmlUrl='u'><outline xmlUrl='nested'/></outline></body></opml>"
    restore = "<opml><body><outline xmlUrl='a'/><outline text='abcdefghij'/></body></opml>"

    failures = [
      {[max_xml_depth: 3], category, :max_xml_depth},
      {[max_feed_metadata_bytes: 40], wide, :max_feed_metadata_bytes},
      {[max_item_bytes: 25], nested, :max_item_bytes},
      {[max_feed_metadata_bytes: 20, max_item_bytes: 21], restore, :max_feed_metadata_bytes}
    ]

    for {opts, xml, key} <- failures do
      assert {{:ok, %{error: {:resource_limit, ^key, _}}}, _} = parse(xml, opts)
    end

    assert {{:halt, s, ""}, [_, {:outline, a}, {:outline, b}, {:complete, _}]} =
             parse("<opml><body><outline xmlUrl='a'/><outline xmlUrl='b'/></body></opml>",
               max_item_bytes: 21
             )

    assert a["xmlUrl"] == "a" and b["xmlUrl"] == "b" and s.root_closed
  end

  test "runner queue limit rejects outlines grown by category paths" do
    xml = "<opml><body><outline text='longcategory'><outline xmlUrl='u'/></outline></body></opml>"
    limit = byte_size(:erlang.term_to_binary({:opml, %{root: %{}, head: %{}}}))
    opts = [max_queue_bytes: limit]

    run = fn -> Runner.start([xml], Handler, &Handler.new(&1, opts), &Runner.classify/1, opts) end
    events = Stream.resource(run, &Runner.next_event/1, &Runner.stop_parser/1) |> Enum.to_list()
    assert [{:opml, _}, {:error, {:resource_limit, :max_queue_bytes, ^limit}}] = events
  end
end
