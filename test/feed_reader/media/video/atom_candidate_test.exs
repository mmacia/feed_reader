defmodule FeedReader.Media.Video.AtomCandidateTest do
  use ExUnit.Case, async: true

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.Video.AtomCandidate

  @youtube_namespace "http://www.youtube.com/xml/schemas/2015"
  @feed %Feed{html_url: "https://example.com/news/"}

  test "uses a matching alternate link or derives the watch URL from its ID" do
    candidate = %Media.Candidate{
      name: {@youtube_namespace, "videoId"},
      identity: {:youtube, "dQw4w9WgXcQ"}
    }

    links = [
      %{"href" => "https://youtube.com/watch?v=abcdefghijk"},
      %{"rel" => "self", "href" => "https://youtube.com/watch?v=dQw4w9WgXcQ"},
      %{"rel" => "alternate", "href" => "https://youtube.com/embed/dQw4w9WgXcQ"}
    ]

    assert %Media{url: "https://youtube.com/embed/dQw4w9WgXcQ", kind: :video, role: :content} =
             AtomCandidate.normalize(candidate, links, @feed)

    assert %Media{url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ"} =
             AtomCandidate.normalize(candidate, [], @feed)
  end

  test "ignores candidates without a valid YouTube video identity" do
    candidate = %Media.Candidate{name: {@youtube_namespace, "videoId"}, identity: nil}
    assert AtomCandidate.normalize(candidate, [], @feed) == nil
  end
end
