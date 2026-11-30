defmodule FeedReader.Media.Video.HTMLTest do
  use ExUnit.Case, async: true

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.{Candidate, Video.HTML}

  test "uses lazy iframe sources only when src is a placeholder" do
    feed = %Feed{html_url: "https://example.com/feed"}

    assert %Media{url: "https://youtu.be/dQw4w9WgXcQ", title: "Clip", width: 640} =
             HTML.normalize_iframe_attributes(
               %{
                 "src" => "about:blank",
                 "data-src" => "#",
                 "data-lazy-src" => "https://youtu.be/dQw4w9WgXcQ",
                 "title" => "Clip",
                 "width" => "640"
               },
               feed
             )

    assert nil ==
             HTML.normalize_iframe_attributes(
               %{
                 "src" => "https://bad.example/player",
                 "data-src" => "https://youtu.be/dQw4w9WgXcQ"
               },
               feed
             )

    assert %Media{url: "https://vimeo.com/123"} =
             HTML.normalize_xhtml_iframe_candidate(
               %Candidate{
                 name: {"http://www.w3.org/1999/xhtml", "iframe"},
                 attributes: %{{nil, "src"} => "https://vimeo.com/123"}
               },
               feed
             )
  end
end
