defmodule FeedReader.Media.Video.HTML do
  @moduledoc false

  alias FeedReader.Media
  alias FeedReader.Media.{Candidate, Normalizer}

  @xhtml_namespace "http://www.w3.org/1999/xhtml"

  def extract_html_media(html, feed) do
    {:ok, nodes} = Floki.parse_fragment(html, attributes_as_maps: true)
    html_nodes(nodes, feed, nil)
  end

  def normalize_xhtml_video_candidate(
        %Candidate{
          name: {@xhtml_namespace, "video"},
          attributes: attributes,
          children: children
        },
        feed
      ) do
    attributes = Map.new(attributes, fn {{_namespace, name}, value} -> {name, value} end)
    metadata = video_metadata(attributes)
    own = normalize_video_source(attributes, feed, metadata)

    sources =
      children
      |> Map.get({@xhtml_namespace, "source"})
      |> List.wrap()
      |> Enum.map(&normalize_video_source(&1, feed, metadata))
      |> Enum.reject(&is_nil/1)

    List.wrap(own) ++ sources
  end

  def normalize_xhtml_iframe_candidate(candidate, feed, opts \\ [])

  def normalize_xhtml_iframe_candidate(
        %Candidate{name: {@xhtml_namespace, "iframe"}, attributes: attributes},
        feed,
        opts
      ) do
    if Keyword.get(opts, :extract_iframes, true) do
      attributes = Map.new(attributes, fn {{_namespace, name}, value} -> {name, value} end)
      normalize_iframe_attributes(attributes, feed)
    end
  end

  def normalize_iframe_attributes(attributes, feed) do
    url =
      attributes
      |> iframe_source()
      |> Normalizer.normalize_media_url(feed)
      |> Normalizer.normalize_video_player_url()

    if url do
      %Media{
        url: url,
        kind: :video,
        role: :content,
        mime_type: nil,
        title: Map.get(attributes, "title"),
        width: Normalizer.parse_dimension(Map.get(attributes, "width")),
        height: Normalizer.parse_dimension(Map.get(attributes, "height"))
      }
    end
  end

  defp html_nodes(nodes, feed, video_metadata),
    do: Stream.flat_map(nodes, &html_node(&1, feed, video_metadata))

  defp html_node({"iframe", attributes, _children}, feed, _video_metadata),
    do: List.wrap(normalize_iframe_attributes(attributes, feed))

  defp html_node({"video", attributes, children}, feed, _video_metadata) do
    metadata = video_metadata(attributes)

    Stream.concat(
      List.wrap(normalize_video_source(attributes, feed, metadata)),
      html_nodes(children, feed, metadata)
    )
  end

  defp html_node({"source", attributes, _children}, feed, video_metadata)
       when not is_nil(video_metadata),
       do: List.wrap(normalize_video_source(attributes, feed, video_metadata))

  defp html_node({_tag, _attributes, children}, feed, video_metadata),
    do: html_nodes(children, feed, video_metadata)

  defp html_node(_node, _feed, _video_metadata), do: []

  defp normalize_video_source(attributes, feed, {title, width, height}) do
    case normalize_video_type(Map.get(attributes, "type")) do
      :skip ->
        nil

      mime_type ->
        url = attributes |> Map.get("src") |> Normalizer.normalize_media_url(feed)

        if url do
          %Media{
            url: url,
            kind: :video,
            role: :content,
            mime_type: mime_type,
            title: Map.get(attributes, "title") || title,
            width: Normalizer.parse_dimension(Map.get(attributes, "width") || width),
            height: Normalizer.parse_dimension(Map.get(attributes, "height") || height)
          }
        end
    end
  end

  defp normalize_video_type(type) do
    case Normalizer.normalize_media_mime_type(type) do
      {:image, _mime_type} -> :skip
      {:audio, _mime_type} -> :skip
      {:video, mime_type} -> mime_type
      _unsupported -> nil
    end
  end

  defp video_metadata(attributes),
    do:
      {Map.get(attributes, "title"), Map.get(attributes, "width"), Map.get(attributes, "height")}

  defp iframe_source(attributes) do
    src = Map.get(attributes, "src")

    if lazy_placeholder?(src),
      do: Enum.find_value(["data-src", "data-lazy-src"], &lazy_value(Map.get(attributes, &1))),
      else: src
  end

  defp lazy_value(value), do: if(lazy_placeholder?(value), do: nil, else: value)

  defp lazy_placeholder?(value) do
    normalized = if is_binary(value), do: value |> String.trim() |> String.downcase(), else: ""

    is_nil(value) or normalized in ["", "#", "about:blank"] or
      String.starts_with?(normalized, "data:image/")
  end
end
