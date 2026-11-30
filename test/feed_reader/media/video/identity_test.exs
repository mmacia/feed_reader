defmodule FeedReader.Media.Video.IdentityTest do
  use ExUnit.Case, async: true

  alias FeedReader.Media.Video.Identity

  test "selects YouTube, playlist, Vimeo, and URL identities" do
    assert Identity.youtube_playlist_id("https://youtube.com/playlist?list=PL123") == "PL123"
    assert Identity.vimeo_video_id("https://player.vimeo.com/video/123") == "123"

    assert Identity.identity("https://youtube.com/watch?v=dQw4w9WgXcQ") ==
             {:youtube, "dQw4w9WgXcQ"}

    assert Identity.identity("https://youtube.com/playlist?list=PL123") ==
             {:youtube_playlist, "PL123"}

    assert Identity.identity("https://vimeo.com/123") == {:vimeo, "123"}

    url = "https://cdn.example/movie.mp4"
    assert Identity.identity(url) == {:url, url}
  end
end
