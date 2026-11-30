defmodule FeedReader.Media.Video.PlayerURLTest do
  use ExUnit.Case, async: true

  alias FeedReader.Media.Video.PlayerURL

  test "recognizes observed provider and PeerTube embed paths by exact host" do
    for {host, path} <- [
          {"www.dailymotion.com", "/embed/video/x7abc"},
          {"fast.wistia.net", "/embed/iframe/abc123"},
          {"embed.ted.com", "/talks/sample_talk"},
          {"videos.example", "/videos/embed/123e4567-e89b-12d3-a456-426614174000"}
        ] do
      assert PlayerURL.recognized_observed_provider?(host, path)
    end

    for {host, path} <- [
          {"notdailymotion.com", "/embed/video/x7abc"},
          {"www.dailymotion.com", "/video/x7abc"},
          {"videos.example", "/videos/embed/not-an-id"}
        ] do
      refute PlayerURL.recognized_observed_provider?(host, path)
    end
  end
end
