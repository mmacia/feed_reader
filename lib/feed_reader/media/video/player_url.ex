defmodule FeedReader.Media.Video.PlayerURL do
  @moduledoc false

  @observed_player_paths [
    {"dailymotion.com", ~r/\A\/embed\/video\/[A-Za-z0-9]+\/?\z/},
    {"www.dailymotion.com", ~r/\A\/embed\/video\/[A-Za-z0-9]+\/?\z/},
    {"videopress.com", ~r/\A\/embed\/[A-Za-z0-9]+\/?\z/},
    {"www.videopress.com", ~r/\A\/embed\/[A-Za-z0-9]+\/?\z/},
    {"fast.wistia.net", ~r/\A\/embed\/iframe\/[A-Za-z0-9]+\/?\z/},
    {"home.wistia.com", ~r/\A\/medias\/[A-Za-z0-9]+\/?\z/},
    {"loom.com", ~r/\A\/embed\/[A-Za-z0-9]+\/?\z/},
    {"www.loom.com", ~r/\A\/embed\/[A-Za-z0-9]+\/?\z/},
    {"tella.tv", ~r/\A\/video\/[A-Za-z0-9_-]+\/embed\/?\z/},
    {"www.tella.tv", ~r/\A\/video\/[A-Za-z0-9_-]+\/embed\/?\z/},
    {"embed.ted.com", ~r/\A\/talks\/[A-Za-z0-9_-]+\/?\z/},
    {"www.tiktok.com", ~r/\A\/(?:embed\/v2|player\/v1)\/[0-9]+\/?\z/}
  ]
  @peertube_path ~r/\A\/videos\/embed\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/?\z/i

  @spec recognized_observed_provider?(String.t(), String.t()) :: boolean()
  def recognized_observed_provider?(host, path) do
    Enum.any?(@observed_player_paths, fn {player_host, pattern} ->
      host == player_host and Regex.match?(pattern, path)
    end) or Regex.match?(@peertube_path, path)
  end

  @spec normalize(term(), map()) :: String.t() | nil
  def normalize(url, rules) when is_binary(url) do
    value = String.trim(url)
    uri = URI.parse(value)

    if allowed_uri?(value, uri), do: normalize_valid_url(value, uri, rules)
  end

  def normalize(_url, _rules), do: nil

  @spec recognized?(term(), map()) :: boolean()
  def recognized?(url, rules) when is_binary(url) do
    value = String.trim(url)
    uri = URI.parse(value)

    allowed_uri?(value, uri) and recognized_uri?(uri, rules)
  end

  def recognized?(_url, _rules), do: false

  defp normalize_valid_url(value, uri, rules) do
    if embedly_widget?(uri),
      do: unwrap_embedly(uri, rules),
      else: recognized_url(value, uri, rules)
  end

  defp recognized_url(value, uri, rules), do: if(recognized_uri?(uri, rules), do: value)

  defp unwrap_embedly(uri, rules) do
    target = Map.get(URI.decode_query(uri.query || ""), "src")
    if recognized?(target, rules), do: String.trim(target)
  end

  defp allowed_uri?(value, uri) do
    scheme = if uri.scheme, do: String.downcase(uri.scheme)
    allowed_scheme? = scheme in ["http", "https"] or (is_nil(scheme) and value =~ ~r/^\/\//)

    is_nil(uri.userinfo) and not is_nil(uri.host) and allowed_scheme?
  end

  defp embedly_widget?(%URI{host: host, path: "/widgets/media.html"}) when is_binary(host),
    do: String.downcase(host) == "cdn.embedly.com"

  defp embedly_widget?(_uri), do: false

  defp recognized_uri?(uri, rules) do
    host = String.downcase(uri.host)
    path = uri.path || ""

    recognized_youtube_family?(host, uri, path, rules) or
      recognized_vimeo?(host, path, rules) or
      recognized_observed_provider?(host, path)
  end

  defp recognized_youtube_family?(host, uri, path, rules) do
    recognized_youtube?(host, uri, path, rules) or
      recognized_youtube_nocookie?(host, uri, path, rules) or
      recognized_short_youtube?(host, path, rules)
  end

  defp recognized_youtube?(host, uri, path, rules) do
    {youtube_hosts, youtube_path, youtube_id, youtube_playlist_path} = rules.youtube
    {_nocookie_hosts, _nocookie_path, nocookie_playlist_path} = rules.youtube_nocookie

    host in youtube_hosts and
      (youtube_video_path?(youtube_path, path, nocookie_playlist_path) or
         youtube_watch_url?(uri, youtube_id) or
         youtube_playlist_url?(uri, youtube_playlist_path, rules.youtube_playlist_id))
  end

  defp recognized_youtube_nocookie?(host, uri, path, rules) do
    {hosts, path_pattern, playlist_path} = rules.youtube_nocookie

    host in hosts and
      (youtube_video_path?(path_pattern, path, playlist_path) or
         youtube_playlist_url?(uri, playlist_path, rules.youtube_playlist_id))
  end

  defp recognized_short_youtube?(host, path, rules) do
    {hosts, pattern} = rules.short
    host in hosts and Regex.match?(pattern, path)
  end

  defp youtube_watch_url?(uri, youtube_id) do
    uri.path == "/watch" and
      Regex.match?(youtube_id, Map.get(URI.decode_query(uri.query || ""), "v", ""))
  end

  defp recognized_vimeo?(host, path, rules) do
    {vimeo_hosts, vimeo_path, player_path} = rules.vimeo

    (host in vimeo_hosts and Regex.match?(vimeo_path, path)) or
      (host == "player.vimeo.com" and Regex.match?(player_path, path))
  end

  defp youtube_video_path?(pattern, path, nocookie_playlist_path) do
    Regex.match?(pattern, path) and not Regex.match?(nocookie_playlist_path, path)
  end

  defp youtube_playlist_url?(uri, pattern, playlist_id) do
    Regex.match?(pattern, uri.path || "") and
      Regex.match?(playlist_id, Map.get(URI.decode_query(uri.query || ""), "list", ""))
  end
end
