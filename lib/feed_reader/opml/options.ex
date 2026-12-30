defmodule FeedReader.OPML.Options do
  @moduledoc false
  alias FeedReader.{Options, XMLResourceLimits}

  @feed_only [:format, :formats, :max_items, :item_filter, :replayable, :keep_file]
  @spec resolve(keyword()) :: {:ok, keyword()} | {:error, {:invalid_option, atom()}}

  def resolve(opts) do
    merged = opts |> Options.resolve() |> Keyword.drop(@feed_only)
    limits = XMLResourceLimits.new(merged)

    with {:ok, chunk_size} <- chunk_size(merged) do
      resolved = [
        chunk_size: chunk_size,
        max_detection_bytes: positive_or(Keyword.get(merged, :max_detection_bytes, 65_536), 0),
        max_xml_events: limits.max_xml_events,
        max_xml_depth: limits.max_xml_depth,
        max_attributes_per_element: limits.max_attributes_per_element,
        max_attribute_bytes: limits.max_attribute_bytes,
        max_feed_metadata_bytes: limits.max_feed_metadata_bytes,
        max_item_bytes: limits.max_item_bytes,
        max_queue_bytes: non_negative(merged, :max_queue_bytes, limits.max_item_bytes),
        max_recovery_buffer_bytes: non_negative(merged, :max_recovery_buffer_bytes, 4_194_304)
      ]

      {:ok, Keyword.merge(merged, resolved)}
    end
  end

  defp chunk_size(opts) do
    value = Keyword.get(opts, :chunk_size, 65_536)
    if is_integer(value) and value > 0, do: {:ok, value}, else: invalid(:chunk_size)
  end

  defp positive_or(value, _fallback) when is_integer(value) and value > 0, do: value
  defp positive_or(_value, fallback), do: fallback

  defp non_negative(opts, key, default) do
    value = Keyword.get(opts, key, default)
    if is_integer(value) and value >= 0, do: value, else: default
  end

  defp invalid(key), do: {:error, {:invalid_option, key}}
end
