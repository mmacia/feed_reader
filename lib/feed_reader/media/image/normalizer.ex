defmodule FeedReader.Media.Image.Normalizer do
  @moduledoc false

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.{Candidate, Normalizer}

  @media_rss_namespace "http://search.yahoo.com/mrss/"

  @spec normalize_content_candidate(Candidate.t(), Feed.t() | nil) ::
          :not_image | {:handled, Media.t() | nil}
  def normalize_content_candidate(
        %Candidate{name: {@media_rss_namespace, "content"}} = candidate,
        feed
      ) do
    medium = candidate |> attribute("medium") |> normalize_medium()
    raw_mime_type = attribute(candidate, "type")
    mime_type = Normalizer.normalize_image_mime_type(raw_mime_type)

    if medium == "image" or not is_nil(mime_type) do
      media =
        if medium in [nil, "image"] and (is_nil(raw_mime_type) or not is_nil(mime_type)) do
          media_rss_resource(candidate, :content, mime_type, feed)
        end

      {:handled, media}
    else
      :not_image
    end
  end

  def normalize_content_candidate(_candidate, _feed), do: :not_image

  def normalize_thumbnail_candidate(
        %Candidate{name: {@media_rss_namespace, "thumbnail"}} = candidate,
        feed
      ) do
    mime_type = Normalizer.normalize_image_mime_type(attribute(candidate, "type"))
    media_rss_resource(candidate, :thumbnail, mime_type, feed)
  end

  def normalize_thumbnail_candidate(_candidate, _feed), do: nil

  defp media_rss_resource(candidate, role, mime_type, feed) do
    url = candidate |> attribute("url") |> Normalizer.normalize_media_url(feed)

    if is_nil(url) do
      nil
    else
      %Media{
        url: url,
        kind: :image,
        role: role,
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
