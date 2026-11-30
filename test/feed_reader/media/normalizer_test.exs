defmodule FeedReader.Media.NormalizerTest do
  use ExUnit.Case, async: true

  alias FeedReader.{Feed, Item, Media}
  alias FeedReader.Media.CandidateSequence
  alias FeedReader.Media.Video.Candidate, as: VideoCandidate
  alias FeedReader.Media.Video.Identity, as: VideoIdentity

  @media_rss "http://search.yahoo.com/mrss/"
  @atom "http://www.w3.org/2005/Atom"
  @xhtml "http://www.w3.org/1999/xhtml"

  test "trims media URLs and resolves single-slash root-relative references" do
    feed = %Feed{
      html_url: "https://example.com/articles/story",
      feed_url: "https://feeds.example.org/rss.xml"
    }

    assert Media.Normalizer.normalize_media_url("  https://cdn.example/image.jpg  ", feed) ==
             "https://cdn.example/image.jpg"

    assert Media.Normalizer.normalize_media_url("  /images/photo.jpg  ", feed) ==
             "https://example.com/images/photo.jpg"

    assert Media.Normalizer.normalize_media_url(" images/photo.jpg ", feed) == "images/photo.jpg"
    assert Media.Normalizer.normalize_media_url(" ?size=large ", feed) == "?size=large"
    assert Media.Normalizer.normalize_media_url(" #preview ", feed) == "#preview"

    assert Media.Normalizer.normalize_media_url(" //cdn.example/image.jpg ", feed) ==
             "//cdn.example/image.jpg"
  end

  test "resolves media URLs with the first available absolute feed base" do
    feed = %Feed{html_url: "/relative/page", feed_url: "https://example.com/feed.xml"}

    assert Media.Normalizer.normalize_media_url("/images/photo.jpg", feed) ==
             "https://example.com/images/photo.jpg"
  end

  test "preserves root-relative media URLs when no absolute feed base exists" do
    feed = %Feed{html_url: "/relative/page", feed_url: nil}

    assert Media.Normalizer.normalize_media_url(" /images/photo.jpg ", feed) ==
             "/images/photo.jpg"

    assert Media.Normalizer.normalize_media_url("/images/photo.jpg", nil) ==
             "/images/photo.jpg"
  end

  test "omits missing or blank media URLs" do
    assert Media.Normalizer.normalize_media_url(nil, %Feed{}) == nil
    assert Media.Normalizer.normalize_media_url(" \n\t ", %Feed{}) == nil
    assert Media.Normalizer.normalize_media_url(123, %Feed{}) == nil
  end

  test "normalizes image MIME types without parameters" do
    assert Media.Normalizer.normalize_image_mime_type(" IMAGE/JPEG ; charset=binary ") ==
             "image/jpeg"

    assert Media.Normalizer.normalize_image_mime_type("image/svg+xml") == "image/svg+xml"
    assert Media.Normalizer.normalize_image_mime_type("image/*") == "image/*"
    assert Media.Normalizer.image_mime_type?("Image/PNG; q=0.8")
  end

  test "normalizes MIME types and identifies supported image, audio and video kinds" do
    assert Media.Normalizer.normalize_mime_type(" Audio/MPEG ; codecs=mp3 ") == "audio/mpeg"
    assert Media.Normalizer.normalize_mime_type("Application/Ogg") == "application/ogg"

    assert Media.Normalizer.normalize_media_mime_type(" AUDIO/MPEG; codecs=mp3 ") ==
             {:audio, "audio/mpeg"}

    assert Media.Normalizer.normalize_media_mime_type("audio/mpeg; malformed parameters") ==
             {:audio, "audio/mpeg"}

    assert Media.Normalizer.normalize_media_mime_type("IMAGE/SVG+XML; charset=utf-8") ==
             {:image, "image/svg+xml"}

    assert Media.Normalizer.normalize_media_mime_type("audio/*") == {:audio, "audio/*"}

    assert Media.Normalizer.normalize_media_mime_type(" VIDEO/MP4 ; codecs=avc1 ") ==
             {:video, "video/mp4"}

    assert Media.Normalizer.normalize_media_mime_type("video/webm") == {:video, "video/webm"}
    assert Media.Normalizer.normalize_media_mime_type("application/octet-stream") == nil
    assert Media.Normalizer.normalize_media_mime_type("text/html") == nil

    for mime_type <- [nil, 123, "", "audio", "audio/", "audio/mpeg/extra", "audio/mpeg extra"] do
      assert Media.Normalizer.normalize_mime_type(mime_type) == nil
      assert Media.Normalizer.normalize_media_mime_type(mime_type) == nil
    end
  end

  test "rejects non-image and malformed MIME types" do
    for mime_type <- [nil, 123, "", "image", "image/", "image/png/extra", "image/png extra"] do
      assert Media.Normalizer.normalize_image_mime_type(mime_type) == nil
      refute Media.Normalizer.image_mime_type?(mime_type)
    end

    assert Media.Normalizer.normalize_image_mime_type("audio/mpeg") == nil
    refute Media.Normalizer.image_mime_type?("text/html; charset=utf-8")
  end

  test "parses only non-negative integer dimensions" do
    assert Media.Normalizer.parse_dimension("320") == 320
    assert Media.Normalizer.parse_dimension("  0  ") == 0
    assert Media.Normalizer.parse_dimension(240) == 240

    for dimension <- [nil, "", "  ", "-1", "1.5", "100px", -1, 1.5, :invalid] do
      assert Media.Normalizer.parse_dimension(dimension) == nil
    end
  end

  test "normalizes Media RSS content when image or audio identity is unambiguous" do
    feed = %Feed{html_url: "https://example.com/articles/story"}

    candidates = [
      {%{"medium" => "IMAGE"}, :image, nil},
      {%{"type" => " IMAGE/JPEG ; q=0.8 "}, :image, "image/jpeg"},
      {%{"medium" => " image ", "type" => "image/png"}, :image, "image/png"},
      {%{"medium" => "   ", "type" => "image/gif"}, :image, "image/gif"},
      {%{"medium" => "audio"}, :audio, nil},
      {%{"medium" => " AUDIO ", "type" => "Audio/MPEG; codecs=mp3"}, :audio, "audio/mpeg"},
      {%{"type" => "audio/aac"}, :audio, "audio/aac"}
    ]

    for {attributes, kind, mime_type} <- candidates do
      candidate = media_rss_candidate("content", Map.put(attributes, "url", " /images/a.jpg "))

      assert %Media{
               url: "https://example.com/images/a.jpg",
               kind: ^kind,
               role: :content,
               mime_type: ^mime_type
             } = Media.Normalizer.normalize_media_rss_candidate(candidate, feed)
    end
  end

  test "omits Media RSS content with missing, unsupported, malformed, or conflicting declarations" do
    invalid_attributes = [
      %{},
      %{"medium" => "video", "type" => "image/jpeg"},
      %{"medium" => "image", "type" => "audio/mpeg"},
      %{"medium" => "audio", "type" => "image/jpeg"},
      %{"medium" => "audio", "type" => "application/octet-stream"},
      %{"type" => "application/octet-stream"},
      %{"medium" => "image", "type" => ""},
      %{"medium" => " "},
      %{"medium" => "audio", "type" => "audio/"},
      %{"medium" => "audio", "type" => "text/html"}
    ]

    for attributes <- invalid_attributes do
      candidate = media_rss_candidate("content", Map.put(attributes, "url", "image.jpg"))
      assert Media.Normalizer.normalize_media_rss_candidate(candidate, %Feed{}) == nil
    end
  end

  test "normalizes Media RSS video declarations and the generic binary exception" do
    feed = %Feed{html_url: "https://example.com/feed"}

    candidates = [
      {%{"medium" => "video"}, nil},
      {%{"medium" => "video", "type" => "video/mp4"}, "video/mp4"},
      {%{"type" => "VIDEO/WEBM; codecs=vp9"}, "video/webm"},
      {%{"medium" => "video", "type" => "application/octet-stream"}, "application/octet-stream"}
    ]

    for {attributes, mime_type} <- candidates do
      candidate = media_rss_candidate("content", Map.put(attributes, "url", "/movie"))

      assert %Media{
               url: "https://example.com/movie",
               kind: :video,
               role: :content,
               mime_type: ^mime_type
             } = Media.Normalizer.normalize_media_rss_candidate(candidate, feed)

      assert {:ok, :video, ^mime_type} = VideoCandidate.normalize_content_type(candidate, feed)
    end

    candidate = media_rss_candidate("content", %{"url" => "/movie", "type" => "video/mp4"})

    assert %Media{kind: :video, mime_type: "video/mp4"} =
             Media.Normalizer.normalize_media_rss_candidate(candidate, feed)
  end

  test "rejects conflicting or unsupported Media RSS video declarations" do
    invalid_attributes = [
      %{"medium" => "video", "type" => "image/jpeg"},
      %{"medium" => "video", "type" => "audio/mpeg"},
      %{"medium" => "video", "type" => "text/html"},
      %{"medium" => "video", "type" => ""},
      %{"medium" => "audio", "type" => "video/mp4"},
      %{"medium" => "image", "type" => "video/mp4"},
      %{"type" => "application/octet-stream"}
    ]

    for attributes <- invalid_attributes do
      candidate = media_rss_candidate("content", Map.put(attributes, "url", "/movie"))

      assert Media.Normalizer.normalize_media_rss_candidate(candidate, %Feed{}) == nil
      assert :skip = VideoCandidate.normalize_content_type(candidate, %Feed{})
    end

    for url <- [nil, " \n\t "] do
      candidate = media_rss_candidate("content", %{"url" => url, "medium" => "video"})
      assert Media.Normalizer.normalize_media_rss_candidate(candidate, %Feed{}) == nil
    end
  end

  test "classifies supported player URLs offline and uses them only without declarations" do
    for url <-
          ~w(https://youtube.com/watch?v=12345678901 //youtube-nocookie.com/embed/12345678901
                  https://www.youtube-nocookie.com/embed/12345678901
                  http://youtu.be/12345678901 https://www.youtu.be/12345678901
                  https://vimeo.com/1 https://www.vimeo.com/2 https://player.vimeo.com/video/1
                  https://m.youtube.com/live/12345678901),
        do: assert(Media.Normalizer.video_player_url?(url))

    for url <-
          ~w(https://youtube.com.evil.test/embed/12345678901 ftp://youtube.com/embed/12345678901
                  https://user@youtube.com/embed/12345678901 https://youtube.com/embed/short),
        do: refute(Media.Normalizer.video_player_url?(url))

    refute Media.Normalizer.video_player_url?(nil)
    assert Media.Normalizer.youtube_video_id(nil) == nil

    for {url, id} <- [
          {"https://youtube.com/watch?v=dQw4w9WgXcQ", "dQw4w9WgXcQ"},
          {"https://www.youtube.com/embed/dQw4w9WgXcQ", "dQw4w9WgXcQ"},
          {"https://m.youtube.com/shorts/dQw4w9WgXcQ", "dQw4w9WgXcQ"}
        ] do
      assert Media.Normalizer.youtube_video_id(url) == id
    end

    assert Media.Normalizer.youtube_video_id("https://youtube.com/watch") == nil
    assert Media.Normalizer.youtube_video_id("https://vimeo.com/123") == nil
  end

  test "recognizes YouTube no-cookie playlist embeds without treating them as videos" do
    for host <- ["youtube-nocookie.com", "www.youtube-nocookie.com"],
        path <- ["/embed/videoseries", "/embed/videoseries/"] do
      url = "https://#{host}#{path}?list=PL123"

      assert Media.Normalizer.video_player_url?(url)
      assert Media.Normalizer.normalize_video_player_url(url) == url
      assert Media.Normalizer.youtube_video_id(url) == nil
    end

    refute Media.Normalizer.video_player_url?("https://youtube-nocookie.com/playlist?list=PL123")
    refute Media.Normalizer.video_player_url?("https://youtube-nocookie.com/embed/videoseries")
  end

  test "extracts identity captures only from matching paths" do
    pattern = ~r/\A\/([0-9]+)\/?\z/

    assert VideoIdentity.capture_id(pattern, "/123") == "123"
    assert VideoIdentity.capture_id(pattern, "/not-an-id") == nil
  end

  test "normalizes Media RSS players, implicit video content, and legacy YouTube Flash URLs" do
    feed = %Feed{html_url: "https://example.com/news/"}
    player = media_rss_candidate("player", %{"url" => "//www.youtube.com/embed/dQw4w9WgXcQ"})

    assert %Media{
             url: "//www.youtube.com/embed/dQw4w9WgXcQ",
             kind: :video,
             role: :content
           } = Media.Normalizer.normalize_media_rss_candidate(player, feed)

    assert %Media{} = VideoCandidate.normalize_player_candidate(player, feed)

    invalid_player = media_rss_candidate("player", %{"url" => "https://example.com/watch"})
    assert Media.Normalizer.normalize_media_rss_candidate(invalid_player, feed) == nil

    implicit_content =
      media_rss_candidate("content", %{"url" => "https://youtube.com/watch?v=dQw4w9WgXcQ"})

    assert %Media{
             url: "https://youtube.com/watch?v=dQw4w9WgXcQ",
             kind: :video,
             mime_type: nil
           } = Media.Normalizer.normalize_media_rss_candidate(implicit_content, feed)

    assert {:ok, :video, nil} = VideoCandidate.normalize_content_type(implicit_content, feed)

    flash =
      media_rss_candidate("content", %{
        "url" => "https://youtube.com/v/dQw4w9WgXcQ",
        "type" => "application/x-shockwave-flash",
        "medium" => " "
      })

    assert %Media{
             url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
             kind: :video,
             mime_type: nil
           } = Media.Normalizer.normalize_media_rss_candidate(flash, feed)

    invalid_flash =
      media_rss_candidate("content", %{
        "url" => "https://example.com/video",
        "type" => "application/x-shockwave-flash"
      })

    assert Media.Normalizer.normalize_media_rss_candidate(invalid_flash, feed) == nil
  end

  test "extracts supported iframe players with lazy sources and normalized metadata" do
    candidate = %Media.Candidate{
      name: {nil, "description"},
      text: """
      <p>Text</p>
        <iframe src="https://youtube.com/embed/dQw4w9WgXcQ" title="Clip &amp; trailer" width="640" height="360"></iframe>
        <iframe src="about:blank" data-src="//player.vimeo.com/video/123"></iframe>
        <iframe src="data:image/gif;base64,abc" data-src="#" data-lazy-src="https://youtu.be/dQw4w9WgXcQ"></iframe>
        <iframe src="https"></iframe>
        <iframe data-src="about:blank"></iframe>
      """
    }

    assert [
             %Media{
               url: "https://youtube.com/embed/dQw4w9WgXcQ",
               kind: :video,
               role: :content,
               title: "Clip & trailer",
               width: 640,
               height: 360
             },
             %Media{url: "//player.vimeo.com/video/123", width: nil, height: nil},
             %Media{url: "https://youtu.be/dQw4w9WgXcQ"}
           ] =
             candidate
             |> Media.Normalizer.normalize_html_candidate(%Feed{})
             |> Enum.to_list()
  end

  test "skips iframe parsing when disabled or when the candidate is not a supported HTML field" do
    candidate = %Media.Candidate{
      name: {nil, "description"},
      text: ~s(<iframe src="https://youtube.com/embed/dQw4w9WgXcQ"></iframe>)
    }

    assert Media.Normalizer.normalize_html_candidate(candidate, %Feed{}, extract_iframes: false) ==
             []

    assert Media.Normalizer.normalize_html_candidate(
             %{candidate | name: {nil, "title"}},
             %Feed{}
           ) == []
  end

  test "recognizes Atom HTML content and summaries by their type attributes" do
    html = ~s(<iframe src="https://youtube.com/embed/dQw4w9WgXcQ"></iframe>)

    for {name, type} <- [
          {"content", " HTML "},
          {"summary", " Text/HTML ; charset=utf-8 "}
        ] do
      candidate = %Media.Candidate{
        name: {@atom, name},
        attributes: %{{nil, "type"} => type},
        text: html
      }

      assert [%Media{url: "https://youtube.com/embed/dQw4w9WgXcQ"}] =
               candidate
               |> Media.Normalizer.normalize_html_candidate(%Feed{})
               |> Enum.to_list()
    end

    plain_candidate = %Media.Candidate{
      name: {@atom, "content"},
      attributes: %{{nil, "type"} => "text/plain"},
      text: html
    }

    assert Media.Normalizer.normalize_html_candidate(plain_candidate, %Feed{}) == []
  end

  test "normalizes Atom XHTML iframe candidates and honors the extraction option" do
    candidate = %Media.Candidate{
      name: {@xhtml, "iframe"},
      attributes: %{
        {nil, "src"} => "https://player.vimeo.com/video/123",
        {nil, "title"} => "Embedded clip",
        {nil, "width"} => "320"
      }
    }

    assert %Media{
             url: "https://player.vimeo.com/video/123",
             kind: :video,
             role: :content,
             title: "Embedded clip",
             width: 320
           } = Media.Normalizer.normalize_xhtml_iframe_candidate(candidate, %Feed{})

    assert Media.Normalizer.normalize_xhtml_iframe_candidate(candidate, %Feed{},
             extract_iframes: false
           ) == nil
  end

  test "recognizes observed platform player paths without accepting lookalikes" do
    for url <- ~w(https://www.dailymotion.com/embed/video/x7tgcz //videopress.com/embed/abc123
                  https://fast.wistia.net/embed/iframe/abc123 https://www.loom.com/embed/abc123
                  https://www.tella.tv/video/abc123/embed https://embed.ted.com/talks/a_talk
                  https://www.tiktok.com/player/v1/1234567890123456789) do
      assert Media.Normalizer.video_player_url?(url)
    end

    for url <- ~w(https://www.dailymotion.com/embed/audio/x7tgcz
                  https://videopress.com/embed/abc123/extra
                  https://fast.wistia.net/embed/project/abc123 https://www.loom.com/share/abc123
                  https://www.tella.tv/video/abc123 https://www.ted.com/talks/a_talk
                  https://www.tiktok.com/@user/video/123 https://dailymotion.com.evil.test/embed/video/x7tgcz
                  https://w.soundcloud.com/player/) do
      refute Media.Normalizer.video_player_url?(url)
    end
  end

  test "recognizes PeerTube embeds and unwraps exactly one recognized Embedly target" do
    id = "550e8400-e29b-41d4-a716-446655440000"
    peertube = "https://videos.example/videos/embed/#{id}"
    target = "https://www.youtube.com/embed/dQw4w9WgXcQ"
    embedly = "https://cdn.embedly.com/widgets/media.html?src=#{URI.encode_www_form(target)}"
    nested = "https://cdn.embedly.com/widgets/media.html?src=#{URI.encode_www_form(target)}"

    nested_embedly =
      "https://cdn.embedly.com/widgets/media.html?src=#{URI.encode_www_form(nested)}"

    assert Media.Normalizer.video_player_url?(peertube)
    assert Media.Normalizer.video_player_url?(embedly)
    assert Media.Normalizer.normalize_video_player_url(embedly) == target

    for url <- [
          "https://videos.example/videos/embed/not-an-id",
          "https://cdn.embedly.com/widgets/media.html",
          "https://cdn.embedly.com/widgets/media.html?src=https%3A%2F%2Fexample.com%2Fpage",
          nested_embedly
        ] do
      refute Media.Normalizer.video_player_url?(url)
    end

    player = media_rss_candidate("player", %{"url" => embedly})

    assert %Media{url: ^target, kind: :video, mime_type: nil} =
             Media.Normalizer.normalize_media_rss_candidate(player, %Feed{})
  end

  test "normalizes Media RSS thumbnails by element semantics and retains image MIME types only" do
    feed = %Feed{html_url: "https://example.com/feed"}

    image_thumbnail =
      media_rss_candidate(
        "thumbnail",
        %{"url" => "/thumb.jpg", "type" => " IMAGE/WEBP ; quality=high ", "width" => "320"},
        "Thumbnail title"
      )

    assert %Media{
             url: "https://example.com/thumb.jpg",
             kind: :image,
             role: :thumbnail,
             mime_type: "image/webp",
             title: "Thumbnail title",
             width: 320
           } = Media.Normalizer.normalize_media_rss_candidate(image_thumbnail, feed)

    non_image_thumbnail =
      media_rss_candidate("thumbnail", %{"url" => "thumb.jpg", "type" => "audio/mpeg"})

    assert %Media{kind: :image, mime_type: nil, role: :thumbnail} =
             Media.Normalizer.normalize_media_rss_candidate(non_image_thumbnail, feed)
  end

  test "omits Media RSS candidates without a usable URL or outside the Media RSS namespace" do
    assert Media.Normalizer.normalize_media_rss_candidate(
             media_rss_candidate("content", %{"medium" => "image", "url" => " \n "}),
             %Feed{}
           ) == nil

    group_candidate = %Media.Candidate{name: {@media_rss, "group"}}
    assert Media.Normalizer.normalize_media_rss_candidate(group_candidate, %Feed{}) == nil
  end

  test "accepts the exact lower-bound budget for image and audio and resets per event" do
    for media <- [
          media("https://example.com/image.jpg"),
          %Media{url: "https://example.com/audio.mp3", kind: :audio, role: :enclosure}
        ] do
      limit = Media.Size.add(0, media)
      normalize = fn :candidate -> [media] end

      for _ <- 1..2 do
        assert {:ok, [^media]} =
                 Media.Normalizer.reduce([:candidate], [max_queue_bytes: limit], normalize)
      end

      assert Media.Normalizer.reduce([:candidate], [max_queue_bytes: limit - 1], normalize) ==
               {:error, {:resource_limit, :max_queue_bytes, limit - 1}}
    end
  end

  test "attaches media against the matching feed or item event budget" do
    media = media("https://example.com/image.jpg")
    {sequence, position} = CandidateSequence.start(CandidateSequence.new())
    sequence = CandidateSequence.complete(sequence, position, :image)
    media_size = Media.Size.add(0, media)

    for {event, result} <- [
          {:feed, %Feed{title: "News"}},
          {:item, %Item{title: "Story"}}
        ] do
      base_size = :erlang.external_size({event, result})
      limit = base_size - 1 + media_size

      assert {:ok, %{media: [^media]}} =
               Media.Normalizer.attach_media(
                 event,
                 result,
                 sequence,
                 [max_queue_bytes: limit],
                 fn :image -> media end
               )

      under_limit = limit - 1

      assert {:error, {:resource_limit, :max_queue_bytes, ^under_limit}} =
               Media.Normalizer.attach_media(
                 event,
                 result,
                 sequence,
                 [max_queue_bytes: under_limit],
                 fn :image -> media end
               )
    end
  end

  test "filtered and blank candidates do not consume the budget" do
    first = media("https://example.com/image.jpg")
    second = media("https://example.com/second.jpg")

    normalize = fn
      :filtered -> :skip
      :blank -> nil
      :first -> first
      :second -> second
    end

    limit = Media.Size.add(Media.Size.add(0, first), second)

    assert {:ok, [^first, ^second]} =
             Media.Normalizer.reduce(
               [:filtered, :blank, :first, :second],
               [max_queue_bytes: limit],
               normalize
             )
  end

  test "stops normalizing candidates as soon as the bound exceeds the budget" do
    first = media("https://example.com/first.jpg")
    second = media("https://example.com/second.jpg")
    limit = Media.Size.add(0, first)

    normalize = fn candidate ->
      Process.put(:normalized_candidates, [candidate | Process.get(:normalized_candidates, [])])
      %{filtered: nil, first: first, second: second, unvisited: :never}[candidate]
    end

    assert {:error, {:resource_limit, :max_queue_bytes, ^limit}} =
             Media.Normalizer.reduce(
               [:filtered, :first, :second, :unvisited],
               [max_queue_bytes: limit],
               normalize
             )

    assert Enum.reverse(Process.get(:normalized_candidates)) == [:filtered, :first, :second]
  end

  test "stops with the normalization resource-limit error" do
    state = %{error: nil}

    assert {:stop, %{error: {:resource_limit, :max_queue_bytes, 10}}} =
             Media.Normalizer.emit_item_result(
               {:error, {:resource_limit, :max_queue_bytes, 10}},
               state
             )
  end

  test "emits a successfully normalized item" do
    caller = self()
    item = %{title: "Article"}
    state = %{event_sink: fn event -> send(caller, {:event, event}) end}

    assert {:ok, ^state} = Media.Normalizer.emit_item_result({:ok, item}, state)
    assert_receive {:event, {:item, ^item}}
  end

  defp media(url), do: %Media{url: url, kind: :image, role: :content}

  defp media_rss_candidate(name, attributes, title \\ nil),
    do: %Media.Candidate{
      name: {@media_rss, name},
      attributes: Map.new(attributes, fn {name, value} -> {{nil, name}, value} end),
      title: title
    }
end
