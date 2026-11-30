defmodule FeedReader.Media.Normalizer do
  @moduledoc false

  alias FeedReader.{Feed, Item, Media, Options, URL}
  alias FeedReader.Media.Audio.Normalizer, as: AudioNormalizer
  alias FeedReader.Media.CandidateSequence
  alias FeedReader.Media.Image.Normalizer, as: ImageNormalizer
  alias FeedReader.Media.Video.Candidate, as: VideoCandidate
  alias FeedReader.Media.Video.Deduplicator, as: VideoDeduplicator
  alias FeedReader.Media.Video.HTML, as: VideoHTML
  alias FeedReader.Media.Video.Identity, as: VideoIdentity
  alias FeedReader.Media.Video.LegacyFlash
  alias FeedReader.Media.Video.PlayerURL, as: VideoPlayerURL

  @media_rss_namespace "http://search.yahoo.com/mrss/"
  @atom_namespace "http://www.w3.org/2005/Atom"
  @xhtml_namespace "http://www.w3.org/1999/xhtml"
  @html_fields [
    {nil, "description"},
    {"http://purl.org/rss/1.0/", "description"},
    {"http://purl.org/rss/1.0/modules/content/", "encoded"}
  ]
  # Matches MIME subtypes such as "svg+xml".
  @mime_token ~r/\A[!#$%&'*+.^_`|~0-9a-z-]+\z/

  @doc "Trims a media URL and resolves single-slash root-relative references."
  @spec normalize_media_url(String.t() | nil, Feed.t() | nil) :: String.t() | nil
  def normalize_media_url(url, feed) when is_binary(url) do
    case String.trim(url) do
      "" -> nil
      "//" <> _ = trimmed -> trimmed
      "/" <> _ = trimmed -> URL.resolve_root_relative(trimmed, feed_bases(feed))
      trimmed -> trimmed
    end
  end

  def normalize_media_url(_url, _feed), do: nil

  @doc "Returns a normalized MIME type, ignoring parameters, or `nil`."
  @spec normalize_mime_type(String.t() | nil) :: String.t() | nil
  def normalize_mime_type(mime_type) when is_binary(mime_type) do
    [type_subtype | _parameters] = String.split(mime_type, ";", parts: 2)
    type_subtype = type_subtype |> String.trim() |> String.downcase()

    case String.split(type_subtype, "/", parts: 2) do
      [type, subtype] ->
        if Regex.match?(@mime_token, type) and Regex.match?(@mime_token, subtype),
          do: type <> "/" <> subtype

      _invalid ->
        nil
    end
  end

  def normalize_mime_type(_mime_type), do: nil

  @doc "Identifies supported video-player URLs offline; it is not a safety or availability check."
  @spec video_player_url?(term()) :: boolean()
  def video_player_url?(url), do: not is_nil(normalize_video_player_url(url))

  @doc false
  @spec normalize_video_player_url(term()) :: String.t() | nil
  def normalize_video_player_url(url), do: VideoPlayerURL.normalize(url, VideoIdentity.rules())

  @doc false
  @spec youtube_video_id(term()) :: String.t() | nil
  def youtube_video_id(url), do: VideoIdentity.youtube_video_id(url)

  @doc "Returns the supported image, audio or video kind and its normalized MIME type."
  @spec normalize_media_mime_type(String.t() | nil) ::
          {:image | :audio | :video, String.t()} | nil
  def normalize_media_mime_type(mime_type) do
    case normalize_mime_type(mime_type) do
      "image/" <> _ = normalized -> {:image, normalized}
      "audio/" <> _ = normalized -> {:audio, normalized}
      "video/" <> _ = normalized -> {:video, normalized}
      _unsupported -> nil
    end
  end

  @doc "Returns a normalized image MIME type, ignoring parameters, or `nil`."
  @spec normalize_image_mime_type(String.t() | nil) :: String.t() | nil
  def normalize_image_mime_type(mime_type) do
    case normalize_media_mime_type(mime_type) do
      {:image, normalized} -> normalized
      _other_kind -> nil
    end
  end

  @doc "Returns whether a MIME type identifies an image."
  @spec image_mime_type?(term()) :: boolean()
  def image_mime_type?(mime_type), do: not is_nil(normalize_image_mime_type(mime_type))

  @doc "Parses a non-negative integer dimension, returning `nil` when invalid."
  @spec parse_dimension(term()) :: non_neg_integer() | nil
  def parse_dimension(dimension) when is_integer(dimension) and dimension >= 0, do: dimension

  def parse_dimension(dimension) when is_binary(dimension) do
    case Integer.parse(String.trim(dimension)) do
      {value, ""} when value >= 0 -> value
      _invalid -> nil
    end
  end

  def parse_dimension(_dimension), do: nil

  @doc "Normalizes an eligible Media RSS content or thumbnail candidate."
  @spec normalize_media_rss_candidate(Media.Candidate.t(), Feed.t() | nil) :: Media.t() | nil

  def normalize_media_rss_candidate(
        %Media.Candidate{name: {@media_rss_namespace, "content"}} = candidate,
        feed
      ) do
    case normalize_youtube_flash(candidate, feed) do
      %Media{} = media ->
        media

      nil ->
        case ImageNormalizer.normalize_content_candidate(candidate, feed) do
          {:handled, media} ->
            media

          :not_image ->
            normalize_non_image_content(candidate, feed)
        end
    end
  end

  def normalize_media_rss_candidate(
        %Media.Candidate{name: {@media_rss_namespace, "player"}} = candidate,
        feed
      ),
      do: VideoCandidate.normalize_player_candidate(candidate, feed)

  def normalize_media_rss_candidate(
        %Media.Candidate{name: {@media_rss_namespace, "thumbnail"}} = candidate,
        feed
      ) do
    ImageNormalizer.normalize_thumbnail_candidate(candidate, feed)
  end

  def normalize_media_rss_candidate(_candidate, _feed), do: nil

  def normalize_html_candidate(candidate, feed, opts \\ [])

  def normalize_html_candidate(
        %Media.Candidate{name: name, attributes: attributes, text: html},
        feed,
        opts
      ) do
    if Keyword.get(opts, :extract_iframes, true) == true and
         (name in @html_fields or atom_html_candidate?(name, attributes)),
       do: VideoHTML.extract_html_media(html, feed),
       else: []
  end

  defp atom_html_candidate?({@atom_namespace, name}, attributes)
       when name in ["content", "summary"] do
    type = attributes[{nil, "type"}] || ""
    type = String.downcase(String.trim(type))

    type == "html" or normalize_mime_type(type) == "text/html"
  end

  defp atom_html_candidate?(_name, _attributes), do: false

  def normalize_xhtml_iframe_candidate(candidate, feed, opts \\ []),
    do: VideoHTML.normalize_xhtml_iframe_candidate(candidate, feed, opts)

  def normalize_xhtml_video_candidate(candidate, feed),
    do: VideoHTML.normalize_xhtml_video_candidate(candidate, feed)

  @doc """
  Reduces candidates within the event queue budget, counting only emitted media.
  Callbacks return `%Media{}` or `nil`/`:skip`. Each call starts at zero and halts
  on the first over-budget value. The exact event-size check remains authoritative.
  """
  @spec reduce(Enumerable.t(), keyword(), (term() -> Media.t() | [Media.t()] | :skip | nil)) ::
          {:ok, [Media.t()]} | {:error, {:resource_limit, :max_queue_bytes, non_neg_integer()}}
  def reduce(candidates, opts, normalize_candidate) when is_function(normalize_candidate, 1) do
    limit = Options.queue_limit(opts)

    candidates
    |> Enum.reduce_while({:ok, [], 0}, fn candidate, acc ->
      reduce_candidate(candidate, acc, limit, normalize_candidate)
    end)
    |> case do
      {:ok, media, _size} -> {:ok, Enum.reverse(media)}
      {:error, _reason} = error -> error
    end
  end

  @doc "Adds normalized media to a feed or item within its event queue budget."
  @spec attach_media(
          :feed | :item,
          Feed.t() | Item.t(),
          CandidateSequence.t(),
          keyword(),
          (term() -> Media.t() | [Media.t()] | :skip | nil)
        ) ::
          {:ok, Feed.t() | Item.t()}
          | {:error, {:resource_limit, :max_queue_bytes, non_neg_integer()}}
  def attach_media(event, result, candidate_sequence, opts, normalize_candidate)
      when event in [:feed, :item] and is_function(normalize_candidate, 1) do
    limit = Options.queue_limit(opts)
    base_size = :erlang.external_size({event, result})
    media_limit = max(0, limit - base_size + 1)
    candidates = CandidateSequence.stream(candidate_sequence)

    {candidates, normalize_candidate} =
      if event == :item do
        candidates =
          candidates
          |> normalize_candidates(normalize_candidate)

        {candidates, fn {_candidate, media} -> media end}
      else
        {candidates, normalize_candidate}
      end

    case reduce(
           candidates,
           Keyword.put(opts, :max_queue_bytes, media_limit),
           normalize_candidate
         ) do
      {:ok, media} ->
        {:ok, %{result | media: media}}

      {:error, _reason} ->
        {:error, {:resource_limit, :max_queue_bytes, limit}}
    end
  end

  @doc false
  def emit_item_result({:ok, item}, state) do
    state.event_sink.({:item, item})
    {:ok, state}
  end

  def emit_item_result({:error, reason}, state), do: {:stop, %{state | error: reason}}

  defp feed_bases(%Feed{html_url: html_url, feed_url: feed_url}), do: [html_url, feed_url]
  defp feed_bases(_feed), do: []

  defp normalize_declared_content(candidate, feed) do
    case VideoCandidate.normalize_content_type(candidate, feed) do
      {:ok, kind, mime_type} -> media_rss_resource(candidate, :content, kind, mime_type, feed)
      :skip -> nil
    end
  end

  defp normalize_youtube_flash(candidate, feed) do
    case LegacyFlash.youtube_watch_url(candidate, feed) do
      url when is_binary(url) ->
        attributes = Map.put(candidate.attributes, {nil, "url"}, url)
        media_rss_resource(%{candidate | attributes: attributes}, :content, :video, nil, feed)

      nil ->
        nil
    end
  end

  defp normalize_non_image_content(candidate, feed) do
    case AudioNormalizer.normalize_content_candidate(candidate, feed) do
      {:handled, media} -> media
      :not_audio -> normalize_declared_content(candidate, feed)
    end
  end

  defp media_rss_resource(candidate, role, kind, mime_type, feed) do
    url = candidate |> attribute("url") |> normalize_media_url(feed)
    url = if kind == :video, do: normalize_video_player_url(url) || url, else: url

    if is_nil(url) do
      nil
    else
      %Media{
        url: url,
        kind: kind,
        role: role,
        mime_type: mime_type,
        title: candidate.title,
        width: candidate |> attribute("width") |> parse_dimension(),
        height: candidate |> attribute("height") |> parse_dimension()
      }
    end
  end

  defp attribute(%Media.Candidate{attributes: attributes}, name),
    do: Map.get(attributes, {nil, name})

  defp reduce_candidate(candidate, {:ok, media, size}, limit, normalize_candidate) do
    case normalize_candidate.(candidate) do
      nil -> {:cont, {:ok, media, size}}
      :skip -> {:cont, {:ok, media, size}}
      %Media{} = item -> append_media(item, media, size, limit)
      items when is_list(items) -> reduce_media_list(items, {:ok, media, size}, limit)
    end
  end

  defp normalize_candidates(candidates, normalize_candidate) do
    {order, groups} =
      Enum.reduce(candidates, {[], %{}}, fn candidate, state ->
        remember_normalized(state, candidate, normalize_candidate.(candidate))
      end)

    Enum.reverse(order)
    |> Enum.map(fn
      {:video, identity} -> VideoDeduplicator.select(Map.fetch!(groups, identity))
      {:other, pair} -> pair
    end)
  end

  defp remember_normalized(state, _candidate, value) when value in [nil, :skip], do: state

  defp remember_normalized(state, candidate, %Media{} = media),
    do: remember_candidate(state, candidate, media)

  defp remember_normalized(state, candidate, media),
    do: Enum.reduce(media, state, &remember_candidate(&2, candidate, &1))

  defp remember_candidate({order, groups}, candidate, %Media{kind: :video, url: url} = media) do
    identity = VideoIdentity.identity(url)
    pair = {candidate, media}

    case Map.fetch(groups, identity) do
      :error ->
        group = %{
          selected: pair,
          priority: VideoDeduplicator.priority(media, identity, html_candidate?(candidate)),
          title: VideoDeduplicator.nonblank_title(media.title),
          width: media.width,
          height: media.height
        }

        {[{:video, identity} | order], Map.put(groups, identity, group)}

      {:ok, group} ->
        priority = VideoDeduplicator.priority(media, identity, html_candidate?(candidate))
        selected = if priority > group.priority, do: pair, else: group.selected

        group = %{
          group
          | selected: selected,
            priority: max(priority, group.priority),
            title: group.title || VideoDeduplicator.nonblank_title(media.title),
            width: group.width || media.width,
            height: group.height || media.height
        }

        {order, Map.put(groups, identity, group)}
    end
  end

  defp remember_candidate({order, groups}, candidate, media),
    do: {[{:other, {candidate, media}} | order], groups}

  defp html_candidate?(%Media.Candidate{name: name}) when name in @html_fields, do: true

  defp html_candidate?(%Media.Candidate{name: {@xhtml_namespace, name}})
       when name in ["iframe", "video"],
       do: true

  defp html_candidate?(%Media.Candidate{name: {@atom_namespace, name}, attributes: attributes})
       when name in ["content", "summary"],
       do: atom_html_candidate?({@atom_namespace, name}, attributes)

  defp html_candidate?(_candidate), do: false

  defp reduce_media_list([], acc, _limit), do: {:cont, acc}

  defp reduce_media_list([item | rest], {:ok, media, size}, limit) do
    case append_media(item, media, size, limit) do
      {:cont, next} -> reduce_media_list(rest, next, limit)
      {:halt, _error} = halt -> halt
    end
  end

  defp append_media(item, media, size, limit) do
    next_size = Media.Size.add(size, item)

    if next_size > limit do
      {:halt, {:error, {:resource_limit, :max_queue_bytes, limit}}}
    else
      {:cont, {:ok, [item | media], next_size}}
    end
  end
end
