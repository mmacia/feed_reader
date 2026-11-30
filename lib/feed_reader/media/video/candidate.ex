defmodule FeedReader.Media.Video.Candidate do
  @moduledoc false

  alias FeedReader.{Feed, Media}
  alias FeedReader.Media.{Candidate, Normalizer}

  @spec normalize_content_type(Candidate.t(), Feed.t() | nil) ::
          {:ok, :video, String.t() | nil} | :skip
  def normalize_content_type(candidate, feed) do
    medium = candidate |> attribute("medium") |> normalize_medium()
    raw_mime_type = attribute(candidate, "type")
    mime_type = Normalizer.normalize_mime_type(raw_mime_type)

    media_type =
      case mime_type do
        "video/" <> _ = normalized -> {:video, normalized}
        _unsupported -> nil
      end

    cond do
      player_only?(candidate, feed, medium, raw_mime_type) ->
        {:ok, :video, nil}

      medium == "video" ->
        content_video(media_type, mime_type, raw_mime_type)

      is_nil(medium) ->
        content_media_without_medium(media_type)

      true ->
        :skip
    end
  end

  @spec normalize_player_candidate(Candidate.t(), Feed.t() | nil) :: Media.t() | nil
  def normalize_player_candidate(candidate, feed) do
    url =
      candidate
      |> attribute("url")
      |> Normalizer.normalize_media_url(feed)
      |> Normalizer.normalize_video_player_url()

    if url, do: %Media{url: url, kind: :video, role: :content, mime_type: nil}
  end

  defp content_video({:video, mime_type}, _normalized, _raw), do: {:ok, :video, mime_type}
  defp content_video(nil, nil, nil), do: {:ok, :video, nil}

  defp content_video(nil, "application/octet-stream", _raw),
    do: {:ok, :video, "application/octet-stream"}

  defp content_video(_media_type, _normalized, _raw), do: :skip

  defp content_media_without_medium({:video, mime_type}), do: {:ok, :video, mime_type}
  defp content_media_without_medium(nil), do: :skip

  defp player_only?(candidate, feed, nil, nil) do
    candidate
    |> attribute("url")
    |> Normalizer.normalize_media_url(feed)
    |> Normalizer.video_player_url?()
  end

  defp player_only?(_candidate, _feed, _medium, _raw_mime_type), do: false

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
