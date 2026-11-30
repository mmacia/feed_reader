defmodule FeedReader.Media.Audio.NormalizerTest do
  use ExUnit.Case, async: true

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.{Audio.Normalizer, Candidate}

  @media_rss "http://search.yahoo.com/mrss/"

  test "normalizes audio-medium and typed Media RSS content" do
    feed = %Feed{html_url: "https://example.com/feed"}

    for {attributes, mime_type} <- [
          {%{"url" => "/sound.mp3", "medium" => " AUDIO "}, nil},
          {%{"url" => "/sound.mp3", "type" => "AUDIO/MPEG; codecs=mp3"}, "audio/mpeg"}
        ] do
      assert {:handled,
              %Media{
                url: "https://example.com/sound.mp3",
                kind: :audio,
                role: :content,
                mime_type: ^mime_type
              }} = Normalizer.normalize_content_candidate(candidate("content", attributes), feed)
    end
  end

  test "rejects conflicting declarations and ignores non-audio candidates" do
    feed = %Feed{}

    for attributes <- [
          %{"medium" => "audio", "type" => "image/jpeg"},
          %{"medium" => "video", "type" => "audio/mpeg"},
          %{"medium" => "audio", "type" => "application/octet-stream"},
          %{"medium" => "audio", "url" => " "}
        ] do
      assert {:handled, nil} =
               Normalizer.normalize_content_candidate(candidate("content", attributes), feed)
    end

    assert :not_audio = Normalizer.normalize_content_candidate(candidate("thumbnail", %{}), feed)
  end

  defp candidate(name, attributes) do
    %Candidate{
      name: {@media_rss, name},
      attributes: Map.new(attributes, fn {key, value} -> {{nil, key}, value} end)
    }
  end
end
