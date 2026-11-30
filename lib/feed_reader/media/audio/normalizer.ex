defmodule FeedReader.Media.Audio.Normalizer do
  @moduledoc false

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.{Candidate, Normalizer}

  @media_rss_namespace "http://search.yahoo.com/mrss/"

  @spec normalize_content_candidate(Candidate.t(), Feed.t() | nil) ::
          :not_audio | {:handled, Media.t() | nil}
  def normalize_content_candidate(
        %Candidate{name: {@media_rss_namespace, "content"}} = candidate,
        feed
      ) do
    medium = candidate |> attribute("medium") |> normalize_medium()
    raw_mime_type = attribute(candidate, "type")
    media_type = Normalizer.normalize_media_mime_type(raw_mime_type)
    mime_type = audio_mime_type(media_type)

    if medium == "audio" or not is_nil(mime_type) do
      media =
        if medium in [nil, "audio"] and (is_nil(raw_mime_type) or not is_nil(mime_type)) do
          media_rss_resource(candidate, mime_type, feed)
        end

      {:handled, media}
    else
      :not_audio
    end
  end

  def normalize_content_candidate(_candidate, _feed), do: :not_audio

  defp audio_mime_type({:audio, mime_type}), do: mime_type
  defp audio_mime_type(_media_type), do: nil

  defp media_rss_resource(candidate, mime_type, feed) do
    url = candidate |> attribute("url") |> Normalizer.normalize_media_url(feed)

    if is_nil(url) do
      nil
    else
      %Media{
        url: url,
        kind: :audio,
        role: :content,
        mime_type: mime_type,
        title: candidate.title,
        width: candidate |> attribute("width") |> Normalizer.parse_dimension(),
        height: candidate |> attribute("height") |> Normalizer.parse_dimension()
      }
    end
  end

  defp attribute(%Candidate{attributes: attributes}, name),
    do: Map.get(attributes, {nil, name})

  defp normalize_medium(medium) when is_binary(medium) do
    case String.trim(medium) |> String.downcase() do
      "" -> nil
      normalized -> normalized
    end
  end

  defp normalize_medium(_medium), do: nil
end
