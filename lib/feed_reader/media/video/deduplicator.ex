defmodule FeedReader.Media.Video.Deduplicator do
  @moduledoc false

  alias FeedReader.Media

  def select(%{selected: {candidate, media}} = group) do
    merged = %{
      media
      | title: nonblank_title(media.title) || group.title,
        width: media.width || group.width,
        height: media.height || group.height
    }

    {candidate, merged}
  end

  def priority(%Media{} = media, {:url, _url}, html_candidate?) do
    {0, source_priority(html_candidate?), if(media.role == :enclosure, do: 1, else: 0)}
  end

  def priority(%Media{} = media, {:vimeo, _id}, html_candidate?) do
    {if(vimeo_private?(media.url), do: 1, else: 0), source_priority(html_candidate?), 0}
  end

  def priority(%Media{}, _identity, html_candidate?),
    do: {0, source_priority(html_candidate?), 0}

  def nonblank_title(title) when is_binary(title),
    do: if(String.trim(title) == "", do: nil, else: title)

  def nonblank_title(_title), do: nil

  defp source_priority(true), do: 0
  defp source_priority(false), do: 1

  defp vimeo_private?(url) do
    uri = URI.parse(url)

    uri.query
    |> then(&Map.get(URI.decode_query(&1 || ""), "h"))
    |> nonblank_title()
    |> is_binary()
  end
end
