defmodule FeedReader.OPML do
  @moduledoc "OPML validation and parsing API; validation checks only a bounded root signature."

  alias FeedReader.{Downloader, Options}
  alias FeedReader.OPML.{Detector, Parser, RemoteResult, Result, Session}
  alias FeedReader.OPML.Options, as: OPMLOptions

  @default_max_detection_bytes 65_536

  @doc "Lazily parses a caller-owned local OPML file into a one-pass event session."
  @spec stream_file(Path.t(), keyword()) ::
          {:ok, FeedReader.OPML.Session.t()} | {:error, term()}
  def stream_file(path, opts \\ []) do
    with {:ok, resolved} <- OPMLOptions.resolve(opts) do
      Parser.stream_file(path, resolved)
    end
  end

  @doc """
  Downloads a remote OPML document into a one-pass event session.

  The session owns the downloaded temporary file. Fully consuming events removes
  it; call `close/1` in an `after` block if enumeration may stop early. Matching
  `:previous_checksum` or a conditional HTTP 304 returns `:not_changed` or
  `:not_modified`. `:replayable` is not supported and is ignored.
  """
  @spec stream(String.t(), keyword()) ::
          {:ok, Session.t() | :not_changed | :not_modified} | {:error, term()}
  def stream(url, opts \\ []) do
    with {:ok, resolved} <- OPMLOptions.resolve(opts) do
      case Downloader.download(url, resolved) do
        {:ok, %{path: _path, fetch: _fetch} = download} -> remote_session(download, resolved)
        result -> result
      end
    end
  end

  defp remote_session(%{path: path, fetch: fetch} = download, opts) do
    case Parser.stream_file(path, opts) do
      {:ok, %Session{events: events}} ->
        {:ok,
         %Session{
           events: close_after_enumeration(events, download),
           fetch: fetch,
           resource: download
         }}

      {:error, reason} ->
        Downloader.close(download)
        {:error, reason}
    end
  end

  defp close_after_enumeration(events, download) do
    Stream.transform(
      events,
      fn -> :ok end,
      fn event, state -> {[event], state} end,
      fn _state ->
        Downloader.close(download)
        []
      end
    )
  end

  @doc "Closes an owned remote OPML session; safe after completion or repeated calls."
  @spec close(Session.t()) :: :ok
  def close(%Session{resource: %{path: _path} = resource}), do: Downloader.close(resource)
  def close(%Session{}), do: :ok

  @doc """
  Downloads and collects a remote OPML document.

  Matching `:previous_checksum` or a conditional HTTP 304 returns `:not_changed`
  or `:not_modified`. Owned downloads are removed after collection; `:keep_file`
  and `:replayable` are not supported.
  """
  @spec fetch_and_parse(String.t(), keyword()) ::
          {:ok, RemoteResult.t() | :not_changed | :not_modified} | {:error, term()}
  def fetch_and_parse(url, opts \\ []) do
    case stream(url, opts) do
      {:ok, %Session{fetch: fetch, events: events} = session} ->
        try do
          with {:ok, result} <- Parser.collect(events) do
            data = result |> Map.from_struct() |> Map.put(:fetch, fetch)
            {:ok, struct(RemoteResult, data)}
          end
        after
          close(session)
        end

      result ->
        result
    end
  end

  @doc "Collects a caller-owned local OPML file into a result."
  @spec parse_file(Path.t(), keyword()) :: {:ok, Result.t()} | {:error, term()}
  def parse_file(path, opts \\ []) do
    with {:ok, resolved} <- OPMLOptions.resolve(opts), do: Parser.parse_file(path, resolved)
  end

  @doc "Collects an OPML binary into a result."
  @spec parse_binary(binary(), keyword()) :: {:ok, Result.t()} | {:error, term()}
  def parse_binary(content, opts \\ [])

  def parse_binary(content, opts) when is_binary(content), do: parse_stream([content], opts)
  def parse_binary(_content, _opts), do: {:error, :invalid_binary}

  @doc "Collects an enumerable of OPML chunks into a result."
  @spec parse_stream(Enumerable.t(), keyword()) :: {:ok, Result.t()} | {:error, term()}
  def parse_stream(chunks, opts \\ []) do
    with {:ok, resolved} <- OPMLOptions.resolve(opts), do: Parser.parse_stream(chunks, resolved)
  end

  @doc "Validates an OPML binary from its bounded prefix."
  @spec validate(binary(), keyword()) :: boolean()
  def validate(content, opts \\ [])

  def validate(content, opts) when is_binary(content),
    do: check(content, detection_limit(Options.resolve(opts)))

  def validate(_content, _opts), do: false

  @doc "Reads at most `:max_detection_bytes` from a file and checks its OPML root."
  @spec validate_file(Path.t(), keyword()) :: boolean()
  def validate_file(path, opts \\ [])

  def validate_file(path, opts) when is_binary(path) do
    with limit when is_integer(limit) <- detection_limit(Options.resolve(opts)),
         {:ok, valid} <- File.open(path, [:read, :binary], &check(IO.binread(&1, limit), limit)) do
      valid
    else
      _error -> false
    end
  end

  def validate_file(_path, _opts), do: false

  @doc """
  Validates a chunk stream's bounded prefix, consuming only inspected input and
  retaining at most `:max_detection_bytes`; reopen input before parsing.
  """
  @spec validate_stream(Enumerable.t(), keyword()) :: boolean()
  def validate_stream(stream, opts \\ []) do
    with limit when is_integer(limit) <- detection_limit(Options.resolve(opts)),
         true <- Enumerable.impl_for(stream) != nil do
      Detector.matches_prefix?(collect_prefix(stream, limit))
    else
      _error -> false
    end
  end

  defp collect_prefix(stream, limit) do
    Enum.reduce_while(stream, {[], 0}, fn
      chunk, {chunks, size} when is_binary(chunk) ->
        take = min(byte_size(chunk), limit - size)
        chunks = [chunk |> binary_part(0, take) |> :binary.copy() | chunks]
        size = size + take
        next = {chunks, size}
        if size == limit, do: {:halt, next}, else: {:cont, next}

      _chunk, _acc ->
        {:halt, :invalid}
    end)
    |> case do
      {chunks, _size} -> chunks |> Enum.reverse() |> IO.iodata_to_binary()
      :invalid -> :invalid
    end
  end

  defp check(prefix, limit) when is_binary(prefix) and is_integer(limit),
    do: prefix |> binary_part(0, min(byte_size(prefix), limit)) |> Detector.matches_prefix?()

  defp check(_prefix, _limit), do: false

  defp detection_limit(opts) do
    limit = Keyword.get(opts, :max_detection_bytes, @default_max_detection_bytes)
    if is_integer(limit) and limit > 0, do: limit
  end
end
