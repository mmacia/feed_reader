defmodule FeedReader.Media.Video.LegacyFlash do
  @moduledoc false

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.Normalizer
  alias FeedReader.Media.Video.Identity

  @flash_mime_type "application/x-shockwave-flash"

  @spec youtube_watch_url(Media.Candidate.t(), Feed.t() | nil) :: String.t() | nil
  def youtube_watch_url(candidate, feed) do
    with @flash_mime_type <- candidate |> attribute("type") |> Normalizer.normalize_mime_type(),
         medium when medium in [nil, "video"] <-
           candidate |> attribute("medium") |> normalize_medium(),
         url when is_binary(url) <-
           candidate |> attribute("url") |> Normalizer.normalize_media_url(feed),
         id when is_binary(id) <- Identity.youtube_video_id(url) do
      "https://www.youtube.com/watch?v=" <> id
    else
      _unsupported -> nil
    end
  end

  defp attribute(%Media.Candidate{attributes: attributes}, name),
    do: Map.get(attributes, {nil, name})

  defp normalize_medium(medium) when is_binary(medium) do
    case String.trim(medium) |> String.downcase() do
      "" -> nil
      normalized -> normalized
    end
  end

  defp normalize_medium(_medium), do: nil
end
