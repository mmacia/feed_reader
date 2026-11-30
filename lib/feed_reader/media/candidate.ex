defmodule FeedReader.Media.Candidate do
  @moduledoc false

  alias FeedReader.XML.{ChildAccumulator, Name}

  @media_rss_namespace "http://search.yahoo.com/mrss/"
  @youtube_namespace "http://www.youtube.com/xml/schemas/2015"
  @youtube_id ~r/\A[A-Za-z0-9_-]{11}\z/

  @type t :: %__MODULE__{
          name: Name.expanded_name(),
          attributes: %{optional(Name.expanded_name()) => String.t()},
          children: map(),
          text: String.t(),
          identity: {:youtube, String.t()} | nil,
          title: String.t() | nil
        }

  defstruct [:name, attributes: %{}, children: %{}, text: "", identity: nil, title: nil]

  @doc "Finalizes a candidate while preserving names resolved in their own scopes."
  @spec finalize(Name.expanded_name(), map(), ChildAccumulator.t(), String.t()) :: t()
  def finalize(name, attributes, children, text) do
    children = ChildAccumulator.finalize(children)

    %__MODULE__{
      name: name,
      attributes: attributes,
      children: children,
      text: text,
      identity: youtube_identity(name, text),
      title: direct_media_title(name, children)
    }
  end

  defp youtube_identity({@youtube_namespace, "videoId"}, text) do
    id = String.trim(text)
    if Regex.match?(@youtube_id, id), do: {:youtube, id}
  end

  defp youtube_identity(_name, _text), do: nil

  defp direct_media_title({@media_rss_namespace, local_name}, children)
       when local_name in ["content", "thumbnail"] do
    children
    |> Map.get({@media_rss_namespace, "title"})
    |> List.wrap()
    |> Enum.find_value(&title_text/1)
  end

  defp direct_media_title(_name, _children), do: nil

  defp title_text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      title -> title
    end
  end

  defp title_text(%{"_text" => value}), do: title_text(value)
  defp title_text(_value), do: nil
end
