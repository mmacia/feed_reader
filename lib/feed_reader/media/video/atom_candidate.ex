defmodule FeedReader.Media.Video.AtomCandidate do
  @moduledoc false

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.Normalizer
  alias FeedReader.Media.Video.Identity

  @youtube_namespace "http://www.youtube.com/xml/schemas/2015"

  @spec normalize(Media.Candidate.t(), term(), Feed.t() | nil) :: Media.t() | nil
  def normalize(
        %Media.Candidate{
          name: {@youtube_namespace, "videoId"},
          identity: {:youtube, id}
        },
        links,
        feed
      ) do
    url = matching_alternate_url(links, id, feed) || "https://www.youtube.com/watch?v=" <> id
    %Media{url: url, kind: :video, role: :content, mime_type: nil}
  end

  def normalize(_candidate, _links, _feed), do: nil

  defp matching_alternate_url(links, id, feed) do
    Enum.find_value(List.wrap(links), fn link ->
      href = link["href"]

      if link["rel"] in [nil, "alternate"] and Identity.youtube_video_id(href) == id,
        do: Normalizer.normalize_media_url(href, feed)
    end)
  end
end
