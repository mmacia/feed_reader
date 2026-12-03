defmodule FeedReader.RSSTest do
  use ExUnit.Case, async: true

  alias FeedReader.{Feed, Formats.RSS, Item, Media}
  alias FeedReader.XML.ChildAccumulator

  @media_rss "http://search.yahoo.com/mrss/"

  @xml ~s(<rss version="2.0"><channel><title>Example</title><description>Latest news</description><link>https://example.com/</link><category>News</category><category>Updates</category><item><title>Story</title><guid isPermaLink="false">story-1</guid><link>/story</link><author>Writer</author><description>Summary</description><content:encoded><![CDATA[<p>Full text</p>]]></content:encoded><pubDate>Mon, 24 Feb 2025 17:00:05 GMT</pubDate></item><item><title> </title><link>https://example.com/second</link><pubDate>not a date</pubDate></item><item><title> </title></item></channel></rss>)

  test "format callback normalizes feed metadata and RSS items" do
    sink = fn event -> send(self(), event) end
    assert {:halt, state, _} = parse(@xml, sink)
    assert state.channel["title"] == "Example"
    assert state.channel["category"] == ["News", "Updates"]
    assert_receive {:feed, %FeedReader.Feed{title: "Example", categories: ["News", "Updates"]}}
    assert_receive {:item, %FeedReader.Item{title: "Story", uuid: "story-1"}}
    assert {:halt, _, _} = parse("<rss version='2.0'><channel/></rss>", sink)
  end

  test "uses an item's GMT pubDate rather than the channel pubDate" do
    xml = """
    <rss version="2.0"><channel>
      <title>Example</title>
      <pubDate>Tue, 20 Oct 2026 15:56:59 GMT</pubDate>
      <item>
        <title>Story</title>
        <pubDate>Fri, 02 Oct 2026 09:20:00 GMT</pubDate>
      </item>
    </channel></rss>
    """

    assert {:ok, %{items: [%Item{published_at: ~U[2026-10-02 09:20:00Z]}]}} =
             FeedReader.parse_binary(xml, format: :rss)
  end

  test "collects item dates by namespace and ignores wrong bindings" do
    xml = """
    <rss version="2.0" xmlns:dcterms="http://purl.org/dc/terms/"><channel>
      <pubDate>Mon, 01 Jan 2024 00:00:00 GMT</pubDate>
      <item><title>Bound</title><dcterms:modified>2026-10-20T08:12:15Z</dcterms:modified></item>
      <item xmlns:dc="http://example.com/not-dc"><title>Wrong</title><dc:date>2026-10-20T09:12:15Z</dc:date></item>
      <item><title>Missing</title></item>
    </channel></rss>
    """

    assert {:ok, %{items: [bound, wrong, missing]}} =
             FeedReader.parse_binary(xml, format: :rss)

    assert bound.published_at == ~U[2026-10-20 08:12:15Z]
    assert wrong.published_at == nil
    assert missing.published_at == nil
  end

  test "keeps an unbound legacy dc:date item date compatible" do
    xml = """
    <rss version="2.0"><channel>
      <item><title>Story</title><dc:date>2026-10-19 22:20:14</dc:date></item>
    </channel></rss>
    """

    assert {:ok, %{items: [%Item{published_at: ~U[2026-10-19 22:20:14Z]}]}} =
             FeedReader.parse_binary(xml, format: :rss)
  end

  test "resolves date namespaces by URI in document scope" do
    xml = """
    <rss version="2.0" xmlns:x="urn:foreign"
         xmlns:d="http://purl.org/dc/elements/1.1/"
         xmlns:t="http://purl.org/dc/terms/"
         xmlns:a="http://www.w3.org/2005/Atom"><channel>
      <pubDate>Mon, 01 Jan 2024 00:00:00 GMT</pubDate>
      <item><title>DC</title><d:date>2026-10-20T08:12:15Z</d:date></item>
      <item><title>DCTerms</title><t:modified>2026-10-21T08:12:15Z</t:modified></item>
      <item><title>Atom</title><a:updated>2026-10-22T08:12:15Z</a:updated></item>
      <item><title>Foreign</title><x:date>2026-10-23T08:12:15Z</x:date></item>
      <item><title>Rebound</title><x:date xmlns:x="http://purl.org/dc/elements/1.1/">2026-10-24T08:12:15Z</x:date></item>
      <item><title>Restored</title><x:date>2026-10-25T08:12:15Z</x:date></item>
      <item xmlns:e="http://purl.org/dc/elements/1.1/"><title>Repeated</title><e:date>not a date</e:date><d:date>2026-10-26T08:12:15Z</d:date></item>
      <item><title>Bad offset</title><pubDate>2026-10-27T08:12:15+99:00</pubDate><d:date>2026-10-27T09:12:15Z</d:date></item>
      <item><title>Missing</title></item>
    </channel></rss>
    """

    assert {:ok, %{items: items}} = FeedReader.parse_binary(xml, format: :rss)

    assert Enum.map(items, & &1.published_at) == [
             ~U[2026-10-20 08:12:15Z],
             ~U[2026-10-21 08:12:15Z],
             ~U[2026-10-22 08:12:15Z],
             nil,
             ~U[2026-10-24 08:12:15Z],
             nil,
             ~U[2026-10-26 08:12:15Z],
             ~U[2026-10-27 09:12:15Z],
             nil
           ]
  end

  test "snapshots and normalizes the feed once for multiple items" do
    sink = fn event -> send(self(), event) end

    xml =
      "<rss version='2.0'><channel><title>Example</title><link>https://example.com/</link>" <>
        "<item><title>First</title><link>/first</link></item>" <>
        "<description>Late description</description>" <>
        "<item><title>Second</title><link>/second</link></item></channel></rss>"

    assert {:halt, state, _} = parse(xml, sink)
    assert state.channel == %{"title" => "Example", "link" => "https://example.com/"}

    assert state.normalized_feed == %Feed{
             title: "Example",
             html_url: "https://example.com/",
             type: :rss
           }

    assert_receive {:feed, %Feed{title: "Example", description: nil}}
    assert_receive {:item, %Item{title: "First", canonical_url: "https://example.com/first"}}
    assert_receive {:item, %Item{title: "Second", canonical_url: "https://example.com/second"}}
  end

  test "emits only RSS owners at their real paths and expanded names" do
    sink = fn event -> send(self(), event) end

    xml =
      ~s(<rss version="2.0" xmlns:x="urn:foreign"><x:channel><title>Foreign</title><item><title>Foreign item</title></item></x:channel>) <>
        ~s(<wrapper><channel><title>Nested</title><item><title>Nested item</title></item></channel></wrapper>) <>
        ~s(<channel><title>Real</title><link>https://example.com/</link><wrapper><item><title>Nested item</title></item></wrapper>) <>
        ~s(<x:item><title>Foreign item</title></x:item><item><title>Actual item</title><link>/story</link></item></channel></rss>)

    assert {:halt, state, _} = parse(xml, sink)
    assert state.channel["title"] == "Real"
    assert_receive {:feed, %Feed{title: "Real"}}

    assert_receive {:item,
                    %Item{title: "Actual item", canonical_url: "https://example.com/story"}}

    refute_receive {:feed, _}
    refute_receive {:item, _}
  end

  test "applies metadata and item limits only within real RSS owner paths" do
    sink = fn _event -> :ok end

    xml =
      "<rss><wrapper><channel><title>ignored</title><item><title>ignored</title></item>" <>
        "</channel></wrapper></rss>"

    assert {:halt, %{limits: %{scope: :none}}, _} =
             parse(xml, sink, max_feed_metadata_bytes: 0, max_item_bytes: 0)

    assert {:ok, %{error: {:resource_limit, :max_feed_metadata_bytes, 0}}} =
             parse("<rss><channel/></rss>", sink, max_feed_metadata_bytes: 0)

    assert {:ok, %{error: {:resource_limit, :max_item_bytes, 0}}} =
             parse("<rss><channel><item/></channel></rss>", sink, max_item_bytes: 0)
  end

  test "preserves relative links when no absolute feed base is available" do
    assert {:ok, %Item{canonical_url: "/story"}} =
             RSS.normalize_item(
               %{"title" => "Story", "link" => "/story"},
               %Feed{html_url: "/"},
               []
             )

    assert {:ok, %Item{canonical_url: "https://example.com/story"}} =
             RSS.normalize_item(
               %{"title" => "Story", "link" => "/story"},
               %Feed{html_url: "/", feed_url: "https://example.com/feed.xml"},
               []
             )
  end

  test "collects scoped item candidates in encounter order without duplicating their raw values" do
    state =
      handle_events(
        [
          {:start_element, {"rss", []}},
          {:start_element, {"channel", []}},
          {:start_element, {"item", []}},
          {:start_element, {"enclosure", [{"url", "enclosure.jpg"}]}},
          {:end_element, "enclosure"},
          {:start_element, {"m:content", [{"xmlns:m", @media_rss}, {"url", "content.jpg"}]}},
          {:start_element, {"m:thumbnail", [{"url", "thumbnail.jpg"}]}},
          {:end_element, "m:thumbnail"},
          {:end_element, "m:content"}
        ],
        RSS.new_parser_state(fn _event -> :ok end, [])
      )

    candidates = Media.CandidateSequence.finalize(state.item_candidate_sequence)

    assert Enum.map(candidates, &{&1.name, &1.attributes[{nil, "url"}]}) == [
             {{nil, "enclosure"}, "enclosure.jpg"},
             {{@media_rss, "content"}, "content.jpg"},
             {{@media_rss, "thumbnail"}, "thumbnail.jpg"}
           ]

    assert state.frames |> hd() |> Map.fetch!(:children) |> ChildAccumulator.finalize() == %{}

    assert {:stop, %{error: :invalid_sax_event}} =
             RSS.handler().handle_event(:end_element, "orphan", %{state | frames: []})
  end

  test "normalizes feed candidates and falls back on queue errors" do
    state = %{
      channel: %{},
      feed_candidate_sequence: %Media.CandidateSequence{
        next_position: 2,
        positions: [1, 0],
        values: %{
          0 => %Media.Candidate{name: {nil, "unknown"}},
          1 => %Media.Candidate{
            name: {nil, "image"},
            children: %{{nil, "url"} => "logo.jpg"}
          }
        }
      }
    }

    assert %Feed{media: [%Media{url: "logo.jpg"}]} = RSS.normalize_feed(state, [])
    assert %Feed{media: []} = RSS.normalize_feed(state, max_queue_bytes: 0)
  end

  test "ignores unsupported RSS item media candidates" do
    candidates = %Media.CandidateSequence{
      positions: [0],
      values: %{0 => %Media.Candidate{name: {nil, "image"}}}
    }

    assert {:ok, %Item{media: []}} = RSS.normalize_item_result(%{}, candidates, %Feed{}, [])
  end

  test "normalizes RSS channel images and preserves feed snapshots" do
    xml =
      ~s(<rss version="2.0"><channel><title>Example</title><link>https://example.com/news</link><image><url> /logo.png </url><title> Company logo </title><width>320</width><height>180</height></image><image><url>/small.png</url><width>invalid</width><height>-1</height></image><item><title>Story</title></item><image><url>/late.png</url></image></channel></rss>)

    assert {:ok, %{feed: feed}} = FeedReader.parse_binary(xml)

    assert Enum.map(feed.media, &{&1.url, &1.role, &1.title, &1.width, &1.height}) == [
             {"https://example.com/logo.png", :logo, "Company logo", 320, 180},
             {"https://example.com/small.png", :logo, nil, nil, nil}
           ]

    path = write_temp(xml)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, %{events: events}} = FeedReader.stream_file(path)
    assert [{:feed, ^feed}, {:item, _}] = Enum.to_list(events)

    assert {:ok, %{feed: %{media: [%Media{url: "logo.png"}]}}} =
             FeedReader.parse_binary(
               "<rss><channel><image><url>logo.png</url></image></channel></rss>"
             )

    assert {:ok, %{feed: %{media: [%Media{url: "https://example.com/logo.png", title: "Logo"}]}}} =
             FeedReader.parse_binary(
               ~s(<r:rss xmlns:r="http://purl.org/rss/1.0/"><r:channel><r:image><r:url>/logo.png</r:url><r:title>Logo</r:title></r:image></r:channel></r:rss>),
               format: :rss,
               feed_url: "https://example.com/feed.xml"
             )
  end

  test "ignores foreign default-namespaced channel fields when resolving media URLs" do
    xml =
      ~s(<rss xmlns:m="#{@media_rss}"><channel><title>Actual feed</title><title xmlns="urn:foreign">Decoy</title><link>https://good.example/news/</link><link xmlns="urn:foreign">https://decoy.example/</link><item><title>Story</title><m:thumbnail url="/photo.jpg"/></item></channel></rss>)

    assert {:ok, %{feed: feed, items: [%Item{media: [%Media{url: url}]}]}} =
             FeedReader.parse_binary(xml, feed_url: "https://source.example/rss.xml")

    assert feed.title == "Actual feed"
    assert feed.html_url == "https://good.example/news/"
    assert url == "https://good.example/photo.jpg"
  end

  test "normalizes prefixed RSS 1.0 feed and item fields and image enclosures" do
    xml =
      ~s(<r:rss xmlns:r="http://purl.org/rss/1.0/"><r:channel><r:title>Feed</r:title><r:link>https://example.com/news/</r:link><r:item><r:title>Story</r:title><r:link>/story</r:link><r:enclosure url="/cover.jpg" type="image/jpeg"/></r:item></r:channel></r:rss>)

    assert {:ok, %{feed: feed, items: [item]}} = FeedReader.parse_binary(xml, format: :rss)
    assert feed.title == "Feed"
    assert feed.html_url == "https://example.com/news/"
    assert item.title == "Story"
    assert item.canonical_url == "https://example.com/story"
    assert [%Media{url: "https://example.com/cover.jpg", role: :enclosure}] = item.media
  end

  test "normalizes image and audio enclosures and Media RSS content on RSS items" do
    xml =
      ~s(<rss version="2.0"><channel><title>Example</title><link>https://example.com/news</link><item><title>Story</title><guid>story</guid><enclosure url=" /cover.jpg " type="IMAGE/JPEG; charset=binary"/><enclosure url="//cdn.example/detail.png" type="image/png"/><m:content xmlns:m="http://search.yahoo.com/mrss/" url="/deferred.jpg" type="image/jpeg"/><enclosure url="/audio.mp3" type="Audio/MPEG; codecs=mp3"/><enclosure url="/clip.mp4" type="video/mp4"/><enclosure url="/clip.webm" type="video/webm"/><enclosure url="/clip.mov" type="video/quicktime"/><enclosure url="/binary" type="application/octet-stream"/><enclosure url="/unknown"/><enclosure url="  " type="image/webp"/><x:enclosure xmlns:x="urn:foreign" url="/foreign.png" type="image/png"/></item><item><title>Second</title><enclosure url="/second.png" type="image/png"/></item></channel></rss>)

    assert {:ok, %{feed: feed, items: [first, second]}} = FeedReader.parse_binary(xml)

    assert feed.media == []

    assert first.media == [
             %Media{
               url: "https://example.com/cover.jpg",
               kind: :image,
               role: :enclosure,
               mime_type: "image/jpeg"
             },
             %Media{
               url: "//cdn.example/detail.png",
               kind: :image,
               role: :enclosure,
               mime_type: "image/png"
             },
             %Media{
               url: "https://example.com/deferred.jpg",
               kind: :image,
               role: :content,
               mime_type: "image/jpeg"
             },
             %Media{
               url: "https://example.com/audio.mp3",
               kind: :audio,
               role: :enclosure,
               mime_type: "audio/mpeg"
             },
             %Media{
               url: "https://example.com/clip.mp4",
               kind: :video,
               role: :enclosure,
               mime_type: "video/mp4"
             },
             %Media{
               url: "https://example.com/clip.webm",
               kind: :video,
               role: :enclosure,
               mime_type: "video/webm"
             },
             %Media{
               url: "https://example.com/clip.mov",
               kind: :video,
               role: :enclosure,
               mime_type: "video/quicktime"
             }
           ]

    assert Enum.map(second.media, & &1.url) == ["https://example.com/second.png"]

    queue_limit =
      [{:feed, feed}, {:item, first}, {:item, second}]
      |> Enum.map(&byte_size(:erlang.term_to_binary(&1)))
      |> Enum.max()

    assert {:ok, %{items: [queued_first, queued_second]}} =
             FeedReader.parse_binary(xml, max_queue_bytes: queue_limit)

    assert [queued_first.media, queued_second.media] == [first.media, second.media]

    path = write_temp(xml)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, %{events: events}} = FeedReader.stream_file(path, max_queue_bytes: queue_limit)

    assert [{:feed, ^feed}, {:item, streamed_first}, {:item, streamed_second}] =
             Enum.to_list(events)

    assert Enum.map([streamed_first, streamed_second], & &1.media) ==
             Enum.map([first, second], & &1.media)
  end

  test "normalizes RSS Media RSS resources in encounter order in collection and streaming" do
    xml =
      ~s(<rss xmlns:m="#{@media_rss}" xmlns:x="urn:foreign"><channel><title>Example</title><link>https://example.com/news</link><item><title>Story</title><enclosure url="/cover.jpg" type="image/jpeg"/><m:content url="/audio.mp3" medium="audio" width="320" height="180"><m:title>Audio</m:title><m:thumbnail url="/audio-thumb.jpg"/></m:content><m:content url="/audio.mp3" type="audio/mpeg"/><m:content url="/content.jpg" medium="image" type="IMAGE/JPEG; q=1" width="640"><m:title>Content</m:title><m:thumbnail url="/nested.jpg"/></m:content><m:group><m:thumbnail url="/group-thumb.jpg"/><m:content url="/group-content.jpg" type="image/png"><m:thumbnail url="/group-nested.jpg"/></m:content></m:group><m:content url="/video.mp4" medium="video"><m:title>Video</m:title><m:thumbnail url="/video-thumb.jpg"/></m:content><m:content url="/typed.mp4" type="video/mp4"/><m:content url="/binary" medium="video" type="application/octet-stream"/><m:content url="/conflict" medium="video" type="image/jpeg"/><description><m:thumbnail url="/ignored.jpg"/></description><x:content url="/foreign.jpg" type="image/png"/></item></channel></rss>)

    assert {:ok, %{items: [item]}} = FeedReader.parse_binary(xml)

    assert Enum.map(item.media, &{&1.url, &1.kind, &1.role, &1.mime_type, &1.title, &1.width}) ==
             [
               {"https://example.com/cover.jpg", :image, :enclosure, "image/jpeg", nil, nil},
               {"https://example.com/audio.mp3", :audio, :content, nil, "Audio", 320},
               {"https://example.com/audio-thumb.jpg", :image, :thumbnail, nil, nil, nil},
               {"https://example.com/audio.mp3", :audio, :content, "audio/mpeg", nil, nil},
               {"https://example.com/content.jpg", :image, :content, "image/jpeg", "Content",
                640},
               {"https://example.com/nested.jpg", :image, :thumbnail, nil, nil, nil},
               {"https://example.com/group-thumb.jpg", :image, :thumbnail, nil, nil, nil},
               {"https://example.com/group-content.jpg", :image, :content, "image/png", nil, nil},
               {"https://example.com/group-nested.jpg", :image, :thumbnail, nil, nil, nil},
               {"https://example.com/video.mp4", :video, :content, nil, "Video", nil},
               {"https://example.com/video-thumb.jpg", :image, :thumbnail, nil, nil, nil},
               {"https://example.com/typed.mp4", :video, :content, "video/mp4", nil, nil},
               {"https://example.com/binary", :video, :content, "application/octet-stream", nil,
                nil}
             ]

    path = write_temp(xml)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, %{events: events}} = FeedReader.stream_file(path)
    assert [{:feed, _feed}, {:item, streamed_item}] = Enum.to_list(events)
    assert streamed_item.media == item.media
  end

  test "recognizes Media RSS players in item, group and content locations across formats" do
    candidates = """
    <m:player url="//www.youtube.com/embed/dQw4w9WgXcQ"/>
    <m:group><m:player url="https://player.vimeo.com/video/123456"/></m:group>
    <m:content url="/wrapper"><m:player url="https://youtube-nocookie.com/embed/abcdefghijk"/></m:content>
    <m:content url="https://youtu.be/dQw4w9WgXcQ"/>
    <m:content url="https://youtu.be/dQw4w9WgXcQ" medium="audio"/>
    <m:player url="https://youtube.com/channel/UC123"/>
    """

    formats = [
      {:rss, "<rss xmlns:m='#{@media_rss}'><channel><item>#{candidates}</item></channel></rss>"},
      {:atom,
       "<feed xmlns='http://www.w3.org/2005/Atom' xmlns:m='#{@media_rss}'><entry>#{candidates}</entry></feed>"},
      {:rdf,
       "<rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#' xmlns:m='#{@media_rss}'><channel/><item>#{candidates}</item></rdf:RDF>"}
    ]

    expected = [
      "//www.youtube.com/embed/dQw4w9WgXcQ",
      "https://player.vimeo.com/video/123456",
      "https://youtube-nocookie.com/embed/abcdefghijk"
    ]

    for {format, xml} <- formats do
      assert {:ok, %{items: [%Item{media: media}]}} = FeedReader.parse_binary(xml, format: format)
      videos = Enum.filter(media, &(&1.kind == :video))
      assert Enum.map(videos, & &1.url) == expected
      assert Enum.all?(videos, &(&1.role == :content and is_nil(&1.mime_type)))
    end
  end

  test "extracts iframe players from RSS and RDF HTML fields without changing stored content" do
    description =
      ~s|<p>Summary</p><iframe src="https://www.youtube.com/embed/dQw4w9WgXcQ" title="Main &amp; clip" width="640" height="360"></iframe><iframe src="about:blank" data-src="//player.vimeo.com/video/123456" title="Lazy"></iframe><script><iframe src="https://vimeo.com/111111"></iframe></script><style>iframe{content:"https://vimeo.com/222222"}</style><iframe src="https://youtube.com.evil.test/embed/dQw4w9WgXcQ" data-src="https://vimeo.com/333333"></iframe><iframe src=|

    encoded =
      ~s|<iframe src="#" data-lazy-src="https://youtube.com/watch?v=abcdefghijk&amp;start=5"></iframe>|

    alias_encoded = ~s|<iframe src="https://player.vimeo.com/video/654321"></iframe>|

    fields =
      ~s|<description><![CDATA[#{description}]]></description><content:encoded><![CDATA[#{encoded}]]></content:encoded><x:encoded><![CDATA[#{alias_encoded}]]></x:encoded><x:encoded/>|

    rss =
      ~s|<rss xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:x="http://purl.org/rss/1.0/modules/content/"><channel><link>https://example.com/</link><item><title>Story</title>#{fields}</item></channel></rss>|

    rdf =
      ~s|<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:x="http://purl.org/rss/1.0/modules/content/"><channel><link>https://example.com/</link></channel><item><title>Story</title>#{fields}</item></rdf:RDF>|

    expected =
      ~w(https://www.youtube.com/embed/dQw4w9WgXcQ //player.vimeo.com/video/123456
                 https://youtube.com/watch?v=abcdefghijk&start=5 https://player.vimeo.com/video/654321)

    for {format, xml} <- [{:rss, rss}, {:rdf, rdf}] do
      assert {:ok, %{items: [item]}} = FeedReader.parse_binary(xml, format: format)

      assert item.content_summary == description and item.content_full == encoded

      assert Enum.map(item.media, &{&1.url, &1.kind, &1.role, &1.mime_type}) ==
               Enum.map(expected, &{&1, :video, :content, nil})

      assert [%Media{title: "Main & clip", width: 640, height: 360}, %Media{title: "Lazy"} | _] =
               item.media

      assert {:ok, %{items: [%Item{media: [], content_summary: ^description}]}} =
               FeedReader.parse_binary(xml, format: format, extract_iframes: false)
    end
  end

  test "extracts HTML5 video URLs and typed source alternates without guessing MIME types" do
    html =
      ~s|<video src="https://cdn.example/movie.mp4" title="Movie" width="640" height="360"><source src="https://cdn.example/movie.webm" type="VIDEO/WEBM; codecs=vp9"/><source src="https://cdn.example/audio.mp3" type="audio/mpeg"/><source src="https://cdn.example/image.jpg" type="image/jpeg"/><source src="https://cdn.example/binary" type="application/octet-stream"/><source src="https://cdn.example/extension.mp4"/></video><video><source src="https://cdn.example/alternate.mp4"/></video>|

    xml =
      "<rss><channel><link>https://example.com/</link><item><title>Story</title>" <>
        "<description><![CDATA[#{html}]]></description></item></channel></rss>"

    assert {:ok, %{items: [%Item{media: media}]}} = FeedReader.parse_binary(xml)

    assert Enum.map(media, &{&1.url, &1.mime_type, &1.title, &1.width, &1.height}) == [
             {"https://cdn.example/movie.mp4", nil, "Movie", 640, 360},
             {"https://cdn.example/movie.webm", "video/webm", "Movie", 640, 360},
             {"https://cdn.example/binary", nil, "Movie", 640, 360},
             {"https://cdn.example/extension.mp4", nil, "Movie", 640, 360},
             {"https://cdn.example/alternate.mp4", nil, nil, nil, nil}
           ]

    assert {:ok, %{items: [%Item{media: []}]}} =
             FeedReader.parse_binary(xml, extract_iframes: false)
  end

  test "deduplicates videos by provider identity and preserves image/audio duplicates per item" do
    xml = """
    <rss xmlns:m="#{@media_rss}"><channel><link>https://example.com/</link>
      <item><title>First</title>
        <enclosure url="/movie.mp4" type="video/mp4"/>
        <m:content url="https://example.com/movie.mp4" medium="video" type="video/mp4"/>
        <m:content url="https://www.youtube.com/watch?v=dQw4w9WgXcQ&amp;start=1" medium="video" type="video/mp4"/>
        <m:player url="https://youtu.be/dQw4w9WgXcQ?t=20"/>
        <m:content url="https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ?autoplay=1"/>
        <m:player url="https://vimeo.com/123456"/>
        <m:player url="https://player.vimeo.com/video/123456?h=private"/>
        <m:player url="https://www.dailymotion.com/embed/video/x7tgcz"/>
        <m:player url="https://www.dailymotion.com/embed/video/x7tgcz"/>
        <m:player url="https://www.dailymotion.com/embed/video/x7tgcz?autoplay=1"/>
        <enclosure url="/cover.png" type="image/png"/><enclosure url="/cover.png" type="image/png"/>
        <enclosure url="/audio.mp3" type="audio/mpeg"/><enclosure url="/audio.mp3" type="audio/mpeg"/>
      </item>
      <item><title>Second</title><m:player url="https://www.youtube.com/embed/dQw4w9WgXcQ"/><m:player url="https://youtu.be/dQw4w9WgXcQ"/></item>
    </channel></rss>
    """

    assert {:ok, %{items: [first, second]}} = FeedReader.parse_binary(xml)

    assert Enum.map(first.media, &{&1.url, &1.kind, &1.role, &1.mime_type}) == [
             {"https://example.com/movie.mp4", :video, :enclosure, "video/mp4"},
             {"https://www.youtube.com/watch?v=dQw4w9WgXcQ&start=1", :video, :content,
              "video/mp4"},
             {"https://player.vimeo.com/video/123456?h=private", :video, :content, nil},
             {"https://www.dailymotion.com/embed/video/x7tgcz", :video, :content, nil},
             {"https://www.dailymotion.com/embed/video/x7tgcz?autoplay=1", :video, :content, nil},
             {"https://example.com/cover.png", :image, :enclosure, "image/png"},
             {"https://example.com/cover.png", :image, :enclosure, "image/png"},
             {"https://example.com/audio.mp3", :audio, :enclosure, "audio/mpeg"},
             {"https://example.com/audio.mp3", :audio, :enclosure, "audio/mpeg"}
           ]

    assert [%Media{url: "https://www.youtube.com/embed/dQw4w9WgXcQ"}] = second.media
  end

  test "keeps YouTube playlists distinct from videos and keys them by list ID" do
    xml =
      ~s|<rss xmlns:m="#{@media_rss}"><channel><item><title>Lists</title><m:player url="https://youtube.com/watch?v=dQw4w9WgXcQ&amp;list=PL111"/><m:player url="https://youtube.com/watch?list=PL111"/><m:player url="https://youtube.com/playlist?list=PL111"/><m:player url="https://youtube.com/embed/videoseries?list=PL111"/><m:player url="https://youtube.com/playlist?list=PL222"/><m:player url="https://youtube.com/watch?v=dQw4w9WgXcQ"/><m:player url="https://youtube-nocookie.com/embed/videoseries?list=PL333"/><m:player url="https://youtube-nocookie.com/embed/videoseries?list=PL333"/><m:player url="https://www.youtube-nocookie.com/embed/videoseries?list=PL444"/></item></channel></rss>|

    assert {:ok, %{items: [%Item{media: media}]}} = FeedReader.parse_binary(xml)

    assert Enum.map(media, & &1.url) == [
             "https://youtube.com/watch?v=dQw4w9WgXcQ&list=PL111",
             "https://youtube.com/watch?list=PL111",
             "https://youtube.com/playlist?list=PL222",
             "https://youtube-nocookie.com/embed/videoseries?list=PL333",
             "https://www.youtube-nocookie.com/embed/videoseries?list=PL444"
           ]
  end

  test "streams duplicate HTML videos within the final event budget" do
    html =
      Enum.map_join(1..12, fn _ ->
        "<iframe src='https://youtube.com/embed/dQw4w9WgXcQ'></iframe>"
      end)

    xml =
      "<rss><channel><title>Feed</title><link>https://example.com/</link><item>" <>
        "<title>Story</title><description><![CDATA[#{html}]]></description></item></channel></rss>"

    assert {:ok, %{feed: feed, items: [%Item{media: [media]} = item]}} =
             FeedReader.parse_binary(xml)

    assert media.url == "https://youtube.com/embed/dQw4w9WgXcQ"

    limit =
      [{:feed, feed}, {:item, item}]
      |> Enum.map(&:erlang.external_size/1)
      |> Enum.max()

    assert {:ok, %{feed: ^feed, items: [^item]}} =
             FeedReader.parse_binary(xml, max_queue_bytes: limit)

    path = write_temp(xml)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, %{events: events}} = FeedReader.stream_file(path, max_queue_bytes: limit)
    assert [{:feed, ^feed}, {:item, ^item}] = Enum.to_list(events)
  end

  test "prefers structured duplicates and enclosures while merging metadata at first position" do
    xml = """
    <rss xmlns:m="#{@media_rss}"><channel><link>https://example.com/</link><item><title>Story</title>
      <description><![CDATA[<iframe src="https://youtube.com/embed/dQw4w9WgXcQ" title="HTML title" width="320" height="240"></iframe>]]></description>
      <enclosure url="/other.mp4" type="video/mp4"/>
      <enclosure url="/cover.png" type="image/png"/>
      <m:content url="https://youtube.com/watch?v=dQw4w9WgXcQ&amp;start=2" medium="video" type="application/octet-stream" width="800"/>
      <m:content url="https://youtu.be/dQw4w9WgXcQ" medium="video" type="video/mp4"><m:title>Later structured</m:title><m:height>480</m:height></m:content>
      <m:content url="/enclosed.mp4" medium="video" type="video/webm" width="640" height="360"><m:title>File title</m:title></m:content>
      <enclosure url="/enclosed.mp4" type="video/mp4"/>
    </item></channel></rss>
    """

    assert {:ok, %{items: [%Item{media: media}]}} = FeedReader.parse_binary(xml)

    assert Enum.map(media, &{&1.url, &1.kind, &1.role, &1.mime_type}) == [
             {"https://youtube.com/watch?v=dQw4w9WgXcQ&start=2", :video, :content,
              "application/octet-stream"},
             {"https://example.com/other.mp4", :video, :enclosure, "video/mp4"},
             {"https://example.com/cover.png", :image, :enclosure, "image/png"},
             {"https://example.com/enclosed.mp4", :video, :enclosure, "video/mp4"}
           ]

    assert [
             %Media{title: "HTML title", width: 800, height: 240},
             _,
             _,
             %Media{title: "File title", width: 640, height: 360}
           ] = media
  end

  test "prefers Vimeo privacy URLs without copying their parameters" do
    xml = """
    <rss xmlns:m="#{@media_rss}"><channel><item><title>Privacy</title>
      <description><![CDATA[<iframe src="https://player.vimeo.com/video/123456?h=html"></iframe><iframe src="https://vimeo.com/987654?h=html"></iframe>]]></description>
      <m:player url="https://vimeo.com/123456"/>
      <m:player url="https://player.vimeo.com/video/987654?h=structured"/>
    </item></channel></rss>
    """

    assert {:ok, %{items: [%Item{media: media}]}} = FeedReader.parse_binary(xml)

    assert Enum.map(media, & &1.url) == [
             "https://player.vimeo.com/video/123456?h=html",
             "https://player.vimeo.com/video/987654?h=structured"
           ]
  end

  test "rejects oversized RSS Media RSS item events" do
    host = "https://" <> String.duplicate("a", 256) <> ".example"
    feed = %Feed{html_url: host, type: :rss}
    item = elem(RSS.normalize_item(%{"title" => "Story", "guid" => "story"}, feed, []), 1)

    media = %Media{
      url: host <> "/cover.jpg",
      kind: :audio,
      role: :content,
      mime_type: "audio/mpeg"
    }

    limit = :erlang.external_size({:item, item}) + Media.Size.add(0, media) - 3

    xml =
      ~s|<rss><channel><title>Example</title><link>#{host}</link><item><title>Story</title><guid>story</guid><m:content xmlns:m="#{@media_rss}" url="/cover.jpg" medium="audio" type="audio/mpeg"/></item></channel></rss>|

    opts = [format: :rss, max_queue_bytes: limit]

    assert {:error, {:resource_limit, :max_queue_bytes, ^limit}} =
             FeedReader.parse_binary(xml, opts)

    path = write_temp(xml)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, %{events: events}} = FeedReader.stream_file(path, opts)

    assert [{:feed, _feed}, {:error, {:resource_limit, :max_queue_bytes, ^limit}}] =
             Enum.to_list(events)
  end

  test "rejects RSS audio enclosure media that exceeds the item-event queue budget" do
    host = "https://" <> String.duplicate("a", 256) <> ".example"
    feed = %Feed{html_url: host, type: :rss}
    item = elem(RSS.normalize_item(%{"title" => "Story", "guid" => "story"}, feed, []), 1)

    media = %Media{
      url: host <> "/cover.jpg",
      kind: :audio,
      role: :enclosure,
      mime_type: "audio/mpeg"
    }

    limit = :erlang.external_size({:item, item}) + Media.Size.add(0, media) - 3

    xml =
      "<rss><channel><title>Example</title><link>#{host}</link><item><title>Story</title>" <>
        "<guid>story</guid><enclosure url=\"/cover.jpg\" type=\"audio/mpeg\"/></item></channel></rss>"

    opts = [format: :rss, max_queue_bytes: limit]

    assert {:error, {:resource_limit, :max_queue_bytes, ^limit}} =
             FeedReader.parse_binary(xml, opts)

    path = write_temp(xml)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, %{events: events}} = FeedReader.stream_file(path, opts)

    assert [{:feed, _feed}, {:error, {:resource_limit, :max_queue_bytes, ^limit}}] =
             Enum.to_list(events)
  end

  test "rejects RSS channel media that exceeds the feed-event queue budget" do
    host = "https://" <> String.duplicate("a", 256) <> ".example"
    feed_url = host <> "/feed.xml"
    media = %Media{url: host <> "/logo.png", kind: :image, role: :logo}
    base_feed = %Feed{feed_url: feed_url, type: :rss}
    base_event_size = byte_size(:erlang.term_to_binary({:feed, base_feed}))
    limit = base_event_size + Media.Size.add(0, media) - 3

    xml = "<rss><channel><image><url>/logo.png</url></image><item/></channel></rss>"
    opts = [format: :rss, feed_url: feed_url, max_queue_bytes: limit]

    assert {:error, {:resource_limit, :max_queue_bytes, ^limit}} =
             FeedReader.parse_binary(xml, opts)

    path = write_temp(xml)
    on_exit(fn -> File.rm(path) end)
    assert {:ok, %{events: events}} = FeedReader.stream_file(path, opts)
    assert [{:error, {:resource_limit, :max_queue_bytes, ^limit}}] = Enum.to_list(events)
  end

  test "collects only channel images before the feed snapshot" do
    xml =
      "<rss><channel><image><url>before.jpg</url></image>" <>
        "<item><title>Story</title></item><image><url>after.jpg</url></image></channel></rss>"

    assert {:halt, state, _} = parse(xml, fn _event -> :ok end)
    candidates = Media.CandidateSequence.finalize(state.feed_candidate_sequence)

    assert [%{name: {nil, "image"}, children: %{{nil, "url"} => "before.jpg"}}] = candidates
  end

  test "stops malformed and over-budget input and rejects orphan SAX events" do
    sink = fn _event -> :ok end
    assert {:error, _} = parse("<rss version='2.0'>", sink)

    assert {:ok, %{error: {:resource_limit, :max_item_bytes, 1}}} =
             parse(@xml, sink, max_item_bytes: 1)

    for {opts, events, error} <- [
          {[max_xml_events: 0], [start_document: [], characters: "x", end_element: "item"],
           {:resource_limit, :max_xml_events, 0}},
          {[], [characters: "x", end_element: "item"], :invalid_sax_event}
        ] do
      state = RSS.new_parser_state(sink, opts)

      for {event, data} <- events do
        assert {:stop, %{error: ^error}} = RSS.handler().handle_event(event, data, state)
      end
    end

    assert %{frames: []} =
             handle_events(
               [start_element: {"orphan", []}, end_element: "orphan"],
               RSS.new_parser_state(sink, [])
             )
  end

  defp parse(xml, sink, opts \\ []),
    do: Saxy.parse_string(xml, RSS.handler(), RSS.new_parser_state(sink, opts))

  defp handle_events(events, state) do
    Enum.reduce(events, state, fn {event, data}, state ->
      {:ok, state} = RSS.handler().handle_event(event, data, state)
      state
    end)
  end

  defp write_temp(contents) do
    path =
      Path.join(System.tmp_dir!(), "feed-reader-rss-#{System.unique_integer([:positive])}.xml")

    File.write!(path, contents)
    path
  end
end
