defmodule FeedReader.Media.Image.NormalizerTest do
  use ExUnit.Case, async: true

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.{Candidate, Image.Normalizer}

  @media_rss "http://search.yahoo.com/mrss/"

  test "handles image content while leaving other declarations to the dispatcher" do
    feed = %Feed{html_url: "https://example.com/feed"}
    image = candidate("content", %{"url" => "/photo.jpg", "type" => "IMAGE/JPEG"})

    assert {:handled, %Media{url: "https://example.com/photo.jpg", mime_type: "image/jpeg"}} =
             Normalizer.normalize_content_candidate(image, feed)

    assert {:handled, nil} =
             Normalizer.normalize_content_candidate(
               candidate("content", %{"medium" => "image", "type" => "audio/mpeg"}),
               feed
             )
  end

  test "normalizes thumbnails and ignores non-image candidates" do
    feed = %Feed{html_url: "https://example.com/feed"}

    assert %Media{kind: :image, role: :thumbnail, mime_type: "image/webp"} =
             Normalizer.normalize_thumbnail_candidate(
               candidate("thumbnail", %{"url" => "thumb.jpg", "type" => "image/webp"}),
               feed
             )

    other = %Candidate{name: {@media_rss, "group"}}
    assert :not_image = Normalizer.normalize_content_candidate(other, feed)
    assert nil == Normalizer.normalize_thumbnail_candidate(other, feed)
  end

  defp candidate(name, attributes) do
    %Candidate{
      name: {@media_rss, name},
      attributes: Map.new(attributes, fn {key, value} -> {{nil, key}, value} end)
    }
  end
end
