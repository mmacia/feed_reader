defmodule FeedReader.Media.Video.LegacyFlashTest do
  use ExUnit.Case, async: true

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.Video.LegacyFlash

  @feed %Feed{html_url: "https://example.com/news/"}

  test "normalizes only valid YouTube Flash candidates to modern watch URLs" do
    flash =
      candidate(%{
        "url" => "https://youtube.com/v/dQw4w9WgXcQ",
        "type" => "application/x-shockwave-flash"
      })

    assert LegacyFlash.youtube_watch_url(flash, @feed) ==
             "https://www.youtube.com/watch?v=dQw4w9WgXcQ"

    unrelated =
      candidate(%{
        "url" => "https://notyoutube.com/v/dQw4w9WgXcQ",
        "type" => "application/x-shockwave-flash"
      })

    refute LegacyFlash.youtube_watch_url(unrelated, @feed)

    audio =
      candidate(%{
        "url" => "https://youtube.com/v/dQw4w9WgXcQ",
        "type" => "application/x-shockwave-flash",
        "medium" => "audio"
      })

    refute LegacyFlash.youtube_watch_url(audio, @feed)
  end

  defp candidate(attributes) do
    %Media.Candidate{
      name: {"http://search.yahoo.com/mrss/", "content"},
      attributes: Map.new(attributes, fn {name, value} -> {{nil, name}, value} end)
    }
  end
end
