defmodule FeedReader.Media.Video.Identity do
  @moduledoc false

  alias FeedReader.Media.Video.PlayerURL

  @youtube_hosts ["youtube.com", "www.youtube.com", "m.youtube.com"]
  @youtube_nocookie_hosts ["youtube-nocookie.com", "www.youtube-nocookie.com"]
  @youtube_short_hosts ["youtu.be", "www.youtu.be"]
  @vimeo_hosts ["vimeo.com", "www.vimeo.com"]
  @youtube_id ~r/\A[A-Za-z0-9_-]{11}\z/
  @youtube_playlist_id ~r/\A[A-Za-z0-9_-]+\z/
  @youtube_path ~r/\A\/(?:embed|v|shorts|live)\/([A-Za-z0-9_-]{11})\/?\z/
  @youtube_short_path ~r/\A\/([A-Za-z0-9_-]{11})\/?\z/
  @youtube_nocookie_path ~r/\A\/embed\/([A-Za-z0-9_-]{11})\/?\z/
  @youtube_playlist_path ~r/\A\/(?:playlist|watch|embed\/videoseries)\/?\z/
  @youtube_nocookie_playlist_path ~r/\A\/embed\/videoseries\/?\z/
  @vimeo_path ~r/\A\/([0-9]+)\/?\z/
  @vimeo_player_path ~r/\A\/video\/([0-9]+)\/?\z/
  @rules %{
    youtube: {@youtube_hosts, @youtube_path, @youtube_id, @youtube_playlist_path},
    youtube_nocookie:
      {@youtube_nocookie_hosts, @youtube_nocookie_path, @youtube_nocookie_playlist_path},
    short: {@youtube_short_hosts, @youtube_short_path},
    vimeo: {@vimeo_hosts, @vimeo_path, @vimeo_player_path},
    youtube_playlist_id: @youtube_playlist_id
  }

  @spec rules() :: map()
  def rules, do: @rules

  @spec youtube_video_id(term()) :: String.t() | nil
  def youtube_video_id(url) when is_binary(url) do
    with player_url when is_binary(player_url) <- PlayerURL.normalize(url, @rules) do
      player_url |> URI.parse() |> youtube_video_id_from_uri()
    end
  end

  def youtube_video_id(_url), do: nil

  defp youtube_video_id_from_uri(uri) do
    host = String.downcase(uri.host)

    cond do
      host in @youtube_hosts -> youtube_video_id_from_youtube(uri)
      host in @youtube_nocookie_hosts -> youtube_video_id_from_nocookie(uri)
      host in @youtube_short_hosts -> capture_id(@youtube_short_path, uri.path)
      true -> nil
    end
  end

  defp youtube_video_id_from_youtube(%URI{path: "/watch"} = uri), do: youtube_watch_id(uri)

  defp youtube_video_id_from_youtube(%URI{path: path}) do
    if youtube_playlist_embed_path?(path), do: nil, else: capture_id(@youtube_path, path)
  end

  defp youtube_video_id_from_nocookie(%URI{path: path}) do
    if youtube_playlist_embed_path?(path), do: nil, else: capture_id(@youtube_nocookie_path, path)
  end

  defp youtube_watch_id(uri) do
    id = Map.get(URI.decode_query(uri.query || ""), "v", "")
    if Regex.match?(@youtube_id, id), do: id
  end

  defp youtube_playlist_embed_path?(path),
    do: Regex.match?(@youtube_nocookie_playlist_path, path || "")

  @spec youtube_playlist_id(term()) :: String.t() | nil
  def youtube_playlist_id(url) do
    if player_url = PlayerURL.normalize(url, @rules) do
      uri = URI.parse(player_url)
      host = String.downcase(uri.host)
      {youtube_hosts, _, _, _} = @rules.youtube
      {nocookie_hosts, _, _} = @rules.youtube_nocookie

      if host in (youtube_hosts ++ nocookie_hosts),
        do: Map.get(URI.decode_query(uri.query || ""), "list")
    end
  end

  @spec vimeo_video_id(term()) :: String.t() | nil
  def vimeo_video_id(url) do
    if player_url = PlayerURL.normalize(url, @rules) do
      uri = URI.parse(player_url)
      {hosts, path, player_path} = @rules.vimeo

      cond do
        String.downcase(uri.host) in hosts -> capture_id(path, uri.path)
        String.downcase(uri.host) == "player.vimeo.com" -> capture_id(player_path, uri.path)
        true -> nil
      end
    end
  end

  @spec identity(String.t()) :: tuple()
  def identity(url) do
    case youtube_video_id(url) do
      id when is_binary(id) -> {:youtube, id}
      nil -> identity_without_youtube_video(url)
    end
  end

  defp identity_without_youtube_video(url) do
    case youtube_playlist_id(url) do
      id when is_binary(id) -> {:youtube_playlist, id}
      nil -> vimeo_or_url_identity(url)
    end
  end

  defp vimeo_or_url_identity(url) do
    case vimeo_video_id(url) do
      id when is_binary(id) -> {:vimeo, id}
      nil -> {:url, url}
    end
  end

  @spec capture_id(Regex.t(), String.t()) :: String.t() | nil
  def capture_id(pattern, path) when is_binary(path) do
    case Regex.run(pattern, path) do
      [_, id] -> id
      _no_match -> nil
    end
  end
end
