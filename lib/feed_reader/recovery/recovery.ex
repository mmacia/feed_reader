defmodule FeedReader.Recovery do
  alias FeedReader.Recovery.{Attributes, Encoding, Entities, Prefix}

  defmodule BufferLimitError do
    defexception [:reason]
    def message(%{reason: reason}), do: inspect(reason)
  end

  @moduledoc """
  Public facade for streaming XML recovery.

  Stages preserve streaming behavior across chunk boundaries. An optional
  `:max_recovery_buffer_bytes` bound stops oversized pending markup with
  `{:resource_limit, :max_recovery_buffer_bytes, limit}`.
  """

  @doc "Returns the encoding declared by an XML prefix, defaulting to UTF-8."
  @spec declared_encoding(binary()) :: :utf8 | :latin1 | :ascii
  def declared_encoding(prefix) do
    case Regex.run(~r/<\?xml\b[^>]*\bencoding\s*=\s*["']([^"']+)["']/is, prefix,
           capture: :all_but_first
         ) do
      [encoding] -> normalize_encoding(encoding)
      _none -> :utf8
    end
  end

  @doc "Normalizes an enumerable of XML chunks without eagerly consuming it."
  @spec normalize(Enumerable.t(), :utf8 | :latin1 | :ascii, keyword()) :: Enumerable.t()
  def normalize(input, encoding, opts \\ []) do
    input
    |> Prefix.normalize(opts)
    |> Encoding.transcode(encoding)
    |> Encoding.normalize_declaration(encoding, opts)
    |> Entities.normalize(opts)
    |> Attributes.normalize(opts)
  end

  def buffer_limit(opts) do
    case Keyword.get(opts, :max_recovery_buffer_bytes) do
      limit when is_integer(limit) and limit >= 0 -> limit
      _invalid -> nil
    end
  end

  def check_buffer!(bytes, limit) when is_integer(limit) and bytes > limit,
    do: raise(BufferLimitError, reason: {:resource_limit, :max_recovery_buffer_bytes, limit})

  def check_buffer!(_bytes, _limit), do: :ok

  defp normalize_encoding(encoding) do
    case String.downcase(encoding) do
      value when value in ["iso-8859-1", "latin1", "latin-1"] -> :latin1
      "us-ascii" -> :ascii
      _utf8 -> :utf8
    end
  end
end
