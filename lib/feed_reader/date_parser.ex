defmodule FeedReader.DateParser do
  @moduledoc """
  Parses raw feed date values into UTC `DateTime` structs.

  The parser accepts a binary, a raw XML value shaped as `%{"_text" => text}`, or
  a list of either form. Repeated values are tried in source order so an invalid
  primary date can fall back to a usable secondary one. `published_at/2` selects
  the first usable date field from a raw item map for a built-in format.

  This module is internal to `FeedReader`. It currently handles ISO 8601
  timestamps with an explicit offset or `Z`, with `T` or a space between the
  date and time. Numeric offsets may be written without a colon or separated by
  whitespace. `GMT`, `UTC`, and `UT` suffixes support an optional numeric
  offset. Common timezone abbreviations use a fixed offset table; abbreviations
  outside that table and full IANA zone names are treated as unmapped, so their
  local wall time follows `:assume_timezone`. Offset-less timestamps are assumed
  UTC by default, and date-only values are midnight UTC by default. Non-ISO RFC 822/2822-style values are handled by a
  narrow tokenizer fallback that reuses the same offset, abbreviation, and
  timezone policy. Two- and three-digit RFC years use the fixed RFC 5322
  obsolete-year policy instead of the tokenizer's current-clock century choice.
  The fallback must consume the complete value, so partial dates, invalid times,
  and trailing junk are rejected.
  """

  @typedoc "Reason a value could not be parsed into a UTC `DateTime`."
  @type reason ::
          :blank
          | :placeholder
          | :invalid_offset
          | :time_only
          | :date_only
          | :missing_timezone
          | :unparseable

  @placeholders MapSet.new(["undefined", "Invalid Date", "null", "N/A", "-", "0000-00-00"])
  @default_options [assume_timezone: :utc, assume_time: :midnight]

  @dublin_core_namespace "http://purl.org/dc/elements/1.1/"
  @dcterms_namespace "http://purl.org/dc/terms/"
  @atom_namespace "http://www.w3.org/2005/Atom"

  # Candidate fields per format, in priority order. Each entry pairs an expanded
  # namespace name with its legacy literal spelling; a field appears only once.
  @candidates %{
    rss: [
      {nil, "pubDate"},
      {{@dublin_core_namespace, "date"}, "dc:date"},
      {{@dcterms_namespace, "modified"}, "dcterms:modified"},
      {{@dcterms_namespace, "created"}, "dcterms:created"},
      {{@atom_namespace, "published"}, "a10:published"},
      {{@atom_namespace, "updated"}, "a10:updated"}
    ],
    atom: [
      {{@atom_namespace, "published"}, "published"},
      {{@atom_namespace, "updated"}, "updated"},
      {{@dublin_core_namespace, "date"}, "dc:date"},
      {{@dcterms_namespace, "modified"}, "dcterms:modified"},
      {{@dcterms_namespace, "created"}, "dcterms:created"}
    ],
    rdf: [
      {{@dublin_core_namespace, "date"}, "dc:date"},
      {{@dcterms_namespace, "modified"}, "dcterms:modified"},
      {{@dcterms_namespace, "created"}, "dcterms:created"},
      {nil, "pubDate"},
      {{@atom_namespace, "updated"}, "a10:updated"}
    ]
  }

  # Matches 24-hour times such as "14:30", "14:30:00", and "14:30:00.250".
  @time_24 ~r/\A(?:[01]?\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:[.,]\d+)?)?\z/

  # Matches 12-hour times such as "10:00 PM", "1:05am", and "12:30:45 pm".
  @time_12 ~r/\A(?:0?[1-9]|1[0-2]):[0-5]\d(?::[0-5]\d(?:[.,]\d+)?)?\s*[AaPp][Mm]\z/

  # Matches any time-like value so malformed times are rejected as such:
  # "25:61", "24:00", and "13:00 PM".
  @time_like ~r/\A\d{1,2}:\d{2}/

  # Matches the start of an ISO 8601 date so malformed ISO values are not
  # handed to the non-ISO fallback: "2026-10-20" and "-0001-11-30".
  @iso_like ~r/\A[+-]?\d{4,6}-\d{2}-\d{2}/

  # Matches ISO 8601 date-only values such as "2026-10-20" and "-0001-11-30".
  @iso_date ~r/\A[+-]?\d{4,6}-\d{2}-\d{2}\z/

  # Matches local timestamps without an offset, with a T or a space between the
  # date and time: "2026-10-20T08:12:15" and "2026-10-19 22:20:14.250".
  @iso_local ~r/\A[+-]?\d{4,6}-\d{2}-\d{2}[Tt ]\d{2}:\d{2}(?::\d{2}(?:[.,]\d+)?)?\z/

  # Matches timestamps with an explicit offset or Z:
  # "2026-10-20T08:12:15Z", "2026-10-19 22:20:14-04:00",
  # and "-0001-11-30T04:56:02Z".
  @iso_offset ~r/\A[+-]?\d{4,6}-\d{2}-\d{2}[Tt ]\d{2}:\d{2}(?::\d{2}(?:[.,]\d+)?)?(?:Z|z|[+-]\d{2}:?\d{2})\z/

  # Matches a local timestamp followed by an offset-like numeric suffix:
  # "2026-10-20T08:12:15 +02:00", "2026-10-19 22:20:14-0400",
  # and "2026-10-20T08:12:15+02".
  @offset_suffix ~r/\A(?<base>.*[Tt ]\d{2}:\d{2}(?::\d{2}(?:[.,]\d+)?)?)\s*(?<sign>[+-])(?<offset>\d[\d:]*)\z/

  # Fixed offsets for common timezone names and abbreviations. Ambiguous names
  # use the documented regional meaning: CST is -06:00, AST is -04:00, and BST
  # is +01:00.
  @zone_abbreviations %{
    "GMT" => 0,
    "UTC" => 0,
    "UT" => 0,
    "EST" => -5 * 3600,
    "EDT" => -4 * 3600,
    "CST" => -6 * 3600,
    "CDT" => -5 * 3600,
    "MST" => -7 * 3600,
    "MDT" => -6 * 3600,
    "PST" => -8 * 3600,
    "PDT" => -7 * 3600,
    "AKST" => -9 * 3600,
    "AKDT" => -8 * 3600,
    "HST" => -10 * 3600,
    "AST" => -4 * 3600,
    "ADT" => -3 * 3600,
    "WET" => 0,
    "WEST" => 1 * 3600,
    "BST" => 1 * 3600,
    "CET" => 1 * 3600,
    "CEST" => 2 * 3600,
    "EET" => 2 * 3600,
    "EEST" => 3 * 3600,
    "MSK" => 3 * 3600,
    "JST" => 9 * 3600,
    "KST" => 9 * 3600,
    "AEST" => 10 * 3600,
    "AEDT" => 11 * 3600,
    "ACST" => 9 * 3600 + 30 * 60,
    "ACDT" => 10 * 3600 + 30 * 60,
    "AWST" => 8 * 3600,
    "NZST" => 12 * 3600,
    "NZDT" => 13 * 3600
  }

  # Matches a local timestamp followed by a zone token and an optional numeric
  # offset: "2026-10-20T08:12:15 GMT", "2026-10-20T08:12:15utc-05:00", and
  # "2026-10-20T08:12:15 America/New_York". A sign inside the zone token is
  # kept only when it is not the start of a numeric offset.
  @zone_suffix ~r/\A(?<base>.*[Tt]\d{2}:\d{2}(?::\d{2}(?:[.,]\d+)?)?)\s*(?<zone>[A-Za-z]{2}[A-Za-z0-9_\/]*(?:[+-](?![0-9])[A-Za-z0-9_\/]+)*)(?<offset>[+-]\d[\d:]*)?\z/i

  # Matches a non-ISO feed value with a trailing numeric offset:
  # "Tue, 20 Oct 2026 16:01:40 +0200" and "19 Oct, 2026 +0530".
  @fallback_offset ~r/\A(?<base>.+?)\s*(?<sign>[+-])(?<offset>\d{1,2}:?\d{0,2})\z/

  # Matches a non-ISO timestamp followed by a zone token:
  # "Tue, 20 Oct 2026 16:01:40 GMT" and "Tue, 20 Oct 2026 16:01:40 EST".
  @fallback_zone ~r/\A(?<base>.*\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?)\s+(?<zone>[A-Za-z]{2,}[A-Za-z0-9_\/]*)\z/

  # Matches a complete US-style slash date. Without this, the tokenizer treats
  # an incomplete "10/2026" as a full date by inventing a day. A following time
  # may be separated by whitespace or a hyphen, as in "10/15/2026 - 07:25".
  @fallback_slash_date ~r/\A(?:[a-z]+\.?\s+)?\d{1,4}\/\d{1,2}\/\d{2,4}(?:\s|-|$)/

  # Matches an RFC-style date whose year is the last numeric date token:
  # "20 Oct 06", "Oct 20, 06", and "Tue, 20 Oct 06 16:01:40". The year is
  # expanded with the fixed RFC 5322 obsolete-year policy before tokenizing.
  @fallback_year ~r/\A
    (?<prefix>
      (?:[A-Za-z]{3,}\.?,?\s+)?
      (?:
        \d{1,2}[\s-]+[A-Za-z]{3,}\.?,?[\s-]+
        |
        [A-Za-z]{3,}\.?,?\s+\d{1,2},?[\s-]+
      )
    )
    (?<year>\d+)
    (?<rest>(?:[Tt\s].*)?)
  \z/x

  @doc """
  Parses a date value or the first usable value from a repeated one.

  Text is trimmed, internal whitespace is collapsed, and one leading `>` is
  removed. Successful results are UTC `DateTime` structs.

  ## Options

  - `:assume_timezone` - `:utc` (default) treats an offset-less timestamp as
    UTC; `:reject` returns `:missing_timezone`.
  - `:assume_time` - `:midnight` (default) treats a date-only value as midnight;
    `:reject` returns `:date_only`.

  Missing or invalid option values use the defaults.

  ## Examples

      iex> FeedReader.DateParser.parse("2026-10-20T08:12:15-04:00")
      {:ok, ~U[2026-10-20 12:12:15Z]}

      iex> FeedReader.DateParser.parse("2026-10-20T08:12:15 +02:00")
      {:ok, ~U[2026-10-20 06:12:15Z]}

      iex> FeedReader.DateParser.parse("2026-10-20T08:12:15 GMT+2")
      {:ok, ~U[2026-10-20 06:12:15Z]}

      iex> FeedReader.DateParser.parse("2026-10-20T08:12:15 EST")
      {:ok, ~U[2026-10-20 13:12:15Z]}

      iex> FeedReader.DateParser.parse("Tue, 20 Oct 2026 16:01:40 +0200")
      {:ok, ~U[2026-10-20 14:01:40Z]}

      iex> FeedReader.DateParser.parse("Fri, 20 Oct 06 16:01:40 GMT")
      {:ok, ~U[2006-10-20 16:01:40Z]}

      iex> FeedReader.DateParser.parse(["undefined", "2026-10-20T08:12:15Z"])
      {:ok, ~U[2026-10-20 08:12:15Z]}

      iex> FeedReader.DateParser.parse("2026-10-20T08:12:15")
      {:ok, ~U[2026-10-20 08:12:15Z]}

      iex> FeedReader.DateParser.parse("2026-10-20")
      {:ok, ~U[2026-10-20 00:00:00Z]}

      iex> FeedReader.DateParser.parse("2026-10-20T08:12:15", assume_timezone: :reject)
      {:error, :missing_timezone}

      iex> FeedReader.DateParser.parse("10:00 PM")
      {:error, :time_only}
  """
  @spec parse(term(), keyword()) :: {:ok, DateTime.t()} | {:error, reason()}
  def parse(value, opts \\ [])

  def parse(values, opts) when is_list(values) do
    opts = options(opts)

    Enum.reduce_while(values, {:error, :blank}, fn value, _ ->
      case parse(value, opts) do
        {:ok, _} = ok -> {:halt, ok}
        {:error, _} = error -> {:cont, error}
      end
    end)
  end

  def parse(%{"_text" => value}, opts), do: parse(value, opts)

  def parse(value, opts) when is_binary(value) do
    opts = options(opts)
    text = normalize(value)

    cond do
      text == "" -> {:error, :blank}
      MapSet.member?(@placeholders, text) -> {:error, :placeholder}
      true -> parse_text(text, opts)
    end
  end

  def parse(_value, _opts), do: {:error, :blank}

  @doc """
  Selects the first usable published date from a raw item map.

  Candidate fields are tried in priority order. Each field is looked up as an
  expanded `{namespace, local_name}` key first and then as its legacy spelling.
  Repeated values are tried in document order, skipping blank, placeholder,
  time-only, or invalid values. Returns `nil` when no candidate is usable.
  """
  @spec published_at(:rss | :atom | :rdf, map()) :: DateTime.t() | nil
  def published_at(format, raw)
      when format in [:rss, :atom, :rdf] and is_map(raw) do
    @candidates
    |> Map.fetch!(format)
    |> Enum.flat_map(&candidate_values(raw, &1))
    |> parse()
    |> case do
      {:ok, datetime} -> datetime
      {:error, _reason} -> nil
    end
  end

  def published_at(_format, _raw), do: nil

  defp candidate_values(raw, {expanded, legacy}) do
    expanded_values = if expanded, do: values(raw, expanded), else: []
    legacy_values = if legacy, do: values(raw, legacy), else: []
    expanded_values ++ legacy_values
  end

  defp values(raw, key) do
    case Map.fetch(raw, key) do
      {:ok, value} -> List.wrap(value)
      :error -> []
    end
  end

  defp options(opts) when is_list(opts) do
    [
      assume_timezone: option(opts, :assume_timezone, :utc, [:utc, :reject]),
      assume_time: option(opts, :assume_time, :midnight, [:midnight, :reject])
    ]
  end

  defp options(_opts), do: @default_options

  defp option(opts, key, default, allowed) do
    value = Keyword.get(opts, key, default)
    if value in allowed, do: value, else: default
  end

  defp normalize(value) do
    value
    |> String.trim()
    |> String.replace(~r/\s+/u, " ")
    |> String.replace_prefix(">", "")
    |> String.trim()
  end

  defp parse_text(text, opts) do
    cond do
      Regex.match?(@time_24, text) or Regex.match?(@time_12, text) -> {:error, :time_only}
      Regex.match?(@time_like, text) -> {:error, :unparseable}
      Regex.match?(@iso_date, text) -> parse_date(text, opts)
      true -> parse_timestamp(text, opts)
    end
  end

  defp parse_date(text, opts) do
    case Date.from_iso8601(text) do
      {:ok, date} -> date_or_reject(date, opts)
      _ -> {:error, :unparseable}
    end
  end

  defp date_or_reject(date, opts) do
    if opts[:assume_time] == :reject do
      {:error, :date_only}
    else
      {:ok, DateTime.new!(date, ~T[00:00:00], "Etc/UTC")}
    end
  end

  defp parse_timestamp(text, opts) do
    normalized =
      text
      |> String.replace(",", ".")
      |> String.replace_suffix("z", "Z")

    case Regex.named_captures(@zone_suffix, normalized) do
      %{"base" => base, "zone" => zone, "offset" => offset} ->
        parse_zone_suffix(base, zone, offset, opts)

      nil ->
        if Regex.match?(@iso_offset, normalized) do
          parse_offset(normalized, opts)
        else
          parse_iso_or_fallback(normalized, text, opts)
        end
    end
  end

  defp parse_iso_or_fallback(normalized, original, opts) do
    case parse_numeric_offset(normalized, opts) do
      {:error, reason} when reason in [:unparseable, :missing_timezone] ->
        if Regex.match?(@iso_like, original) do
          {:error, reason}
        else
          parse_fallback(original, opts)
        end

      result ->
        result
    end
  end

  defp parse_zone_suffix(base, zone, offset, opts) when offset in [nil, ""] do
    with {:ok, naive} <- parse_iso_naive(base) do
      apply_zone(naive, zone, opts)
    end
  end

  defp parse_zone_suffix(base, _zone, offset, _opts) do
    with {:ok, seconds} <- parse_zone_offset(offset),
         {:ok, naive} <- parse_iso_naive(base) do
      {:ok, to_utc(naive, seconds)}
    end
  end

  defp parse_zone_offset(<<sign::binary-size(1), digits::binary>>) do
    case digits |> normalize_zone_offset() |> offset_seconds() do
      {:ok, seconds} -> {:ok, signed_offset(sign, seconds)}
      :error -> {:error, :invalid_offset}
    end
  end

  defp apply_zone(naive, zone, opts) do
    case Map.fetch(@zone_abbreviations, String.upcase(zone)) do
      {:ok, seconds} -> {:ok, to_utc(naive, seconds)}
      :error -> apply_timezone_policy(naive, opts)
    end
  end

  defp normalize_zone_offset(digits) do
    case String.split(digits, ":", parts: 2) do
      [hours] -> pad_zone_hours(hours)
      [hours, minutes] -> pad_zone_hours(hours) <> ":" <> minutes
    end
  end

  defp pad_zone_hours(<<hour>>), do: "0" <> <<hour>>
  defp pad_zone_hours(hours), do: hours

  defp parse_offset(text, opts) do
    case DateTime.from_iso8601(text) do
      {:ok, datetime, _offset} -> {:ok, datetime}
      _ -> parse_numeric_offset(text, opts)
    end
  end

  defp parse_numeric_offset(text, opts) do
    case Regex.named_captures(@offset_suffix, text) do
      %{"base" => base, "sign" => sign, "offset" => offset} ->
        with {:ok, seconds} <- offset_seconds(offset),
             {:ok, naive} <- parse_iso_naive(base) do
          {:ok, to_utc(naive, signed_offset(sign, seconds))}
        else
          :error -> {:error, :invalid_offset}
          {:error, _} = error -> error
        end

      nil ->
        parse_local(text, opts)
    end
  end

  defp parse_iso_naive(text) do
    with true <- Regex.match?(@iso_local, text),
         {:ok, naive} <- NaiveDateTime.from_iso8601(text) do
      {:ok, naive}
    else
      _ -> {:error, :unparseable}
    end
  end

  defp signed_offset("+", seconds), do: seconds
  defp signed_offset("-", seconds), do: -seconds

  defp to_utc(naive, offset_seconds) do
    naive
    |> NaiveDateTime.add(-offset_seconds, :second)
    |> DateTime.from_naive!("Etc/UTC")
  end

  defp offset_seconds(offset) do
    case Regex.run(~r/\A(\d{2})(?::?(\d{2}))?\z/, offset) do
      [_, hours] -> build_offset(hours, "00")
      [_, hours, minutes] -> build_offset(hours, minutes)
      _ -> :error
    end
  end

  defp build_offset(hours, minutes) do
    with {hours, ""} <- Integer.parse(hours),
         {minutes, ""} <- Integer.parse(minutes),
         true <- hours in 0..23 and minutes in 0..59 do
      {:ok, hours * 3600 + minutes * 60}
    else
      _ -> :error
    end
  end

  defp parse_fallback(text, opts) do
    {base, suffix} = split_fallback_suffix(text)

    with {:ok, base} <- normalize_short_year(base),
         {:ok, value} <- tokenizer_value(base) do
      apply_fallback(value, suffix, opts)
    end
  end

  # RFC 5322 section 4.3 obsolete years: 00-49 mean 2000-2049, 50-99 mean
  # 1950-1999, and a three-digit year means 1900 plus its value. Rewrite the
  # year before tokenizing so its current-clock century choice never leaks
  # into results. Single-digit and longer forms are not unambiguous RFC years.
  defp normalize_short_year(text) do
    case Regex.named_captures(@fallback_year, text) do
      %{"prefix" => prefix, "year" => year, "rest" => rest} ->
        case String.length(year) do
          2 -> {:ok, prefix <> two_digit_year(year) <> rest}
          3 -> {:ok, prefix <> Integer.to_string(1900 + String.to_integer(year)) <> rest}
          4 -> {:ok, text}
          _ -> {:error, :unparseable}
        end

      nil ->
        {:ok, text}
    end
  end

  defp two_digit_year(year) do
    value = String.to_integer(year)
    Integer.to_string(if value <= 49, do: 2000 + value, else: 1900 + value)
  end

  defp split_fallback_suffix(text) do
    case Regex.named_captures(@fallback_offset, text) do
      %{"base" => base, "sign" => sign, "offset" => offset} ->
        {base, {:offset, sign, offset}}

      nil ->
        split_zone_suffix(text)
    end
  end

  defp split_zone_suffix(text) do
    case Regex.named_captures(@fallback_zone, text) do
      %{"base" => base, "zone" => zone} -> {base, {:zone, zone}}
      nil -> {text, nil}
    end
  end

  defp tokenizer_value(text) do
    with true <- complete_fallback?(text),
         {:ok, value} <-
           DateTimeParser.parse(text, parsers: [DateTimeParser.Parser.Tokenizer]) do
      case value do
        %DateTime{} = datetime -> {:ok, DateTime.to_naive(datetime)}
        %NaiveDateTime{} = naive -> {:ok, naive}
        %Date{} = date -> {:ok, date}
        _other -> {:error, :unparseable}
      end
    else
      _ -> {:error, :unparseable}
    end
  end

  # The tokenizer accepts partial input, including a date with an invalid or
  # truncated time. Require it to consume the complete value.
  defp complete_fallback?(text) do
    cleaned = DateTimeParser.Formatters.clean(text)

    if String.contains?(cleaned, "/") and
         not Regex.match?(@fallback_slash_date, cleaned) do
      false
    else
      case parse_complete(cleaned) do
        {:ok, _tokens, "", _context, _line, _offset} -> true
        _ -> false
      end
    end
  end

  defp parse_complete(cleaned) do
    if String.contains?(cleaned, "/") do
      DateTimeParser.Combinators.parse_datetime_us(cleaned)
    else
      DateTimeParser.Combinators.parse_datetime(cleaned)
    end
  end

  defp apply_fallback(%Date{} = date, suffix, opts) do
    if opts[:assume_time] == :reject do
      {:error, :date_only}
    else
      naive = NaiveDateTime.new!(date, ~T[00:00:00])

      case suffix do
        nil -> {:ok, to_utc(naive, 0)}
        _ -> apply_fallback_suffix(naive, suffix, opts)
      end
    end
  end

  defp apply_fallback(%NaiveDateTime{} = naive, suffix, opts) do
    apply_fallback_suffix(naive, suffix, opts)
  end

  defp apply_fallback_suffix(naive, nil, opts) do
    apply_timezone_policy(naive, opts)
  end

  defp apply_fallback_suffix(naive, {:offset, sign, offset}, _opts) do
    case offset_seconds(offset) do
      {:ok, seconds} -> {:ok, to_utc(naive, signed_offset(sign, seconds))}
      :error -> {:error, :invalid_offset}
    end
  end

  defp apply_fallback_suffix(naive, {:zone, zone}, opts) do
    apply_zone(naive, zone, opts)
  end

  defp parse_local(text, opts) do
    with {:ok, naive} <- parse_iso_naive(text) do
      apply_timezone_policy(naive, opts)
    end
  end

  defp apply_timezone_policy(naive, opts) do
    if opts[:assume_timezone] == :utc do
      {:ok, to_utc(naive, 0)}
    else
      {:error, :missing_timezone}
    end
  end
end
