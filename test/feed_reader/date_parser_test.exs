defmodule FeedReader.DateParserTest do
  use ExUnit.Case, async: true

  doctest FeedReader.DateParser

  alias FeedReader.DateParser

  @dc "http://purl.org/dc/elements/1.1/"
  @dcterms "http://purl.org/dc/terms/"
  @atom "http://www.w3.org/2005/Atom"

  test "parses ISO timestamps with explicit offsets" do
    cases = [
      {"2026-10-20T08:12:15Z", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15+02:00", ~U[2026-10-20 06:12:15Z]},
      {"2026-10-20T08:12:15-04:00", ~U[2026-10-20 12:12:15Z]},
      {"2026-10-20T08:12:15.999999-04:00", ~U[2026-10-20 12:12:15.999999Z]},
      {"2026-10-20T08:12:15,999999-04:00", ~U[2026-10-20 12:12:15.999999Z]},
      {"2026-10-20T08:12:15z", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15-00:00", ~U[2026-10-20 08:12:15Z]},
      {"-0001-11-30T04:56:02Z", ~U[-0001-11-30 04:56:02Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, parsed} = DateParser.parse(value)
      assert parsed == expected
    end
  end

  test "parses numeric offsets the standard ISO parser cannot consume" do
    cases = [
      {"2026-10-20T08:12:15 +02:00", ~U[2026-10-20 06:12:15Z]},
      {"2026-10-20T08:12:15 -04:00", ~U[2026-10-20 12:12:15Z]},
      {"2026-10-20T08:12:15 +0200", ~U[2026-10-20 06:12:15Z]},
      {"2026-10-20T08:12:15-0400", ~U[2026-10-20 12:12:15Z]},
      {"2026-10-20T08:12:15+02", ~U[2026-10-20 06:12:15Z]},
      {"2026-10-20T08:12:15 -04", ~U[2026-10-20 12:12:15Z]},
      {"2026-10-20T08:12:15.999999 +02:00", ~U[2026-10-20 06:12:15.999999Z]},
      {"2026-10-20T08:12:15 +23:59", ~U[2026-10-19 08:13:15Z]},
      {"-0001-11-30T04:56:02 +02:00", ~U[-0001-11-30 02:56:02Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, parsed} = DateParser.parse(value)
      assert parsed == expected
    end

    assert {:ok, ~U[2026-10-20 06:12:15Z]} =
             DateParser.parse("2026-10-20T08:12:15 +02:00", assume_timezone: :reject)
  end

  test "parses space-separated timestamps with explicit offsets" do
    cases = [
      {"2026-10-19 22:20:14", ~U[2026-10-19 22:20:14Z]},
      {"2026-10-19 22:20:14Z", ~U[2026-10-19 22:20:14Z]},
      {"2026-10-19 22:20:14+02:00", ~U[2026-10-19 20:20:14Z]},
      {"2026-10-19 22:20:14 +0200", ~U[2026-10-19 20:20:14Z]},
      {"2026-10-19 22:20:14-0400", ~U[2026-10-20 02:20:14Z]},
      {"2026-10-19 22:20:14 +02", ~U[2026-10-19 20:20:14Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, parsed} = DateParser.parse(value)
      assert parsed == expected
    end

    assert {:ok, ~U[2026-10-19 22:20:14Z]} =
             DateParser.parse("2026-10-19 22:20:14Z", assume_timezone: :reject)

    assert {:ok, ~U[2026-10-19 20:20:14Z]} =
             DateParser.parse("2026-10-19 22:20:14 +0200", assume_timezone: :reject)

    assert {:error, :missing_timezone} =
             DateParser.parse("2026-10-19 22:20:14", assume_timezone: :reject)

    assert {:error, :invalid_offset} =
             DateParser.parse("2026-10-19 22:20:14 +2460")
  end

  test "parses GMT, UTC, and UT suffixes" do
    cases = [
      {"2026-10-20T08:12:15 GMT", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15 UTC", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15 UT", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15 gmt", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15 GMT+2", ~U[2026-10-20 06:12:15Z]},
      {"2026-10-20T08:12:15 GMT-5", ~U[2026-10-20 13:12:15Z]},
      {"2026-10-20T08:12:15 UTC-05:00", ~U[2026-10-20 13:12:15Z]},
      {"2026-10-20T08:12:15 utc+05:30", ~U[2026-10-20 02:42:15Z]},
      {"2026-10-20T08:12:15UTC+02:00", ~U[2026-10-20 06:12:15Z]},
      {"2026-10-20T08:12:15.999999 GMT+2", ~U[2026-10-20 06:12:15.999999Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, parsed} = DateParser.parse(value)
      assert parsed == expected
    end

    assert {:ok, ~U[2026-10-20 06:12:15Z]} =
             DateParser.parse("2026-10-20T08:12:15 GMT+2", assume_timezone: :reject)
  end

  test "parses mapped timezone abbreviations" do
    cases = [
      {"2026-10-20T08:12:15 EST", ~U[2026-10-20 13:12:15Z]},
      {"2026-10-20T08:12:15 edt", ~U[2026-10-20 12:12:15Z]},
      {"2026-10-20T08:12:15 CST", ~U[2026-10-20 14:12:15Z]},
      {"2026-10-20T08:12:15 AST", ~U[2026-10-20 12:12:15Z]},
      {"2026-10-20T08:12:15 BST", ~U[2026-10-20 07:12:15Z]},
      {"2026-10-20T08:12:15 JST", ~U[2026-10-19 23:12:15Z]},
      {"2026-10-20T08:12:15 ACST", ~U[2026-10-19 22:42:15Z]},
      {"2026-10-20T08:12:15 NZDT", ~U[2026-10-19 19:12:15Z]},
      {"2026-10-20T08:12:15 HST", ~U[2026-10-20 18:12:15Z]},
      {"2026-10-20T08:12:15 WET", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15.999999 AEST", ~U[2026-10-19 22:12:15.999999Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, parsed} = DateParser.parse(value)
      assert parsed == expected
    end
  end

  test "treats unmapped abbreviations and IANA names as local wall time" do
    for value <- ["2026-10-20T08:12:15 IST", "2026-10-20T08:12:15 America/New_York"] do
      assert {:ok, ~U[2026-10-20 08:12:15Z]} = DateParser.parse(value)
      assert {:error, :missing_timezone} = DateParser.parse(value, assume_timezone: :reject)
    end
  end

  test "keeps an explicit offset next to a zone token" do
    assert {:ok, ~U[2026-10-20 12:12:15Z]} =
             DateParser.parse("2026-10-20T08:12:15 EST-04:00")

    assert {:ok, ~U[2026-10-20 12:12:15Z]} =
             DateParser.parse("2026-10-20T08:12:15-04:00")
  end

  test "parses RFC 822 and 2822 timestamps" do
    cases = [
      {"Tue, 20 Oct 2026 16:01:40 GMT", ~U[2026-10-20 16:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40 GMT+02", ~U[2026-10-20 14:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40 +0200", ~U[2026-10-20 14:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40 -0430", ~U[2026-10-20 20:31:40Z]},
      {"Tue, 20 Oct 2026 16:01:40 +0000", ~U[2026-10-20 16:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40  +0200", ~U[2026-10-20 14:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40 EST", ~U[2026-10-20 21:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40", ~U[2026-10-20 16:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40.123456 +0200", ~U[2026-10-20 14:01:40.123456Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, parsed} = DateParser.parse(value)
      assert parsed == expected
    end
  end

  test "keeps explicit offsets and the timezone policy in the fallback" do
    assert {:ok, ~U[2026-10-20 14:01:40Z]} =
             DateParser.parse("Tue, 20 Oct 2026 16:01:40 +0200", assume_timezone: :reject)

    assert {:error, :missing_timezone} =
             DateParser.parse("Tue, 20 Oct 2026 16:01:40", assume_timezone: :reject)

    for value <- ["Tue, 20 Oct 2026 16:01:40 IST", "Tue, 20 Oct 2026 16:01:40 America/New_York"] do
      assert {:ok, ~U[2026-10-20 16:01:40Z]} = DateParser.parse(value)
      assert {:error, :missing_timezone} = DateParser.parse(value, assume_timezone: :reject)
    end
  end

  test "parses RFC date-only values" do
    assert {:ok, ~U[2026-10-19 00:00:00Z]} = DateParser.parse("19 Oct, 2026")
    assert {:ok, ~U[2026-10-18 18:30:00Z]} = DateParser.parse("19 Oct, 2026 +0530")
    assert {:error, :date_only} = DateParser.parse("19 Oct, 2026", assume_time: :reject)

    assert {:error, :date_only} =
             DateParser.parse("19 Oct, 2026 +0530", assume_time: :reject)
  end

  test "rejects invalid GMT and UTC offsets" do
    for value <- [
          "2026-10-20T08:12:15 GMT+24",
          "2026-10-20T08:12:15 GMT+02:60",
          "2026-10-20T08:12:15 UTC+02000",
          "2026-10-20T08:12:15 UTC+2:3"
        ] do
      assert {:error, :invalid_offset} = DateParser.parse(value)
    end
  end

  test "rejects invalid numeric offsets" do
    for value <- [
          "2026-10-20T08:12:15+2460",
          "2026-10-20T08:12:15+02:60",
          "2026-10-20T08:12:15+24:00",
          "2026-10-20T08:12:15+02:3",
          "2026-10-20T08:12:15+02000",
          "2026-10-20T08:12:15 +02:3",
          "2026-10-20T08:12:15 +02000",
          "19 Oct, 2026 +2460"
        ] do
      assert {:error, :invalid_offset} = DateParser.parse(value)
    end
  end

  test "does not treat the final day of a date-only value as an offset" do
    assert {:ok, ~U[2026-10-20 00:00:00Z]} = DateParser.parse("2026-10-20")
    assert {:error, :date_only} = DateParser.parse("2026-10-20", assume_time: :reject)
  end

  test "extracts text, strips one leading >, and tries repeated values" do
    expected = ~U[2026-10-20 08:12:15Z]
    assert {:ok, ^expected} = DateParser.parse(%{"_text" => "2026-10-20T08:12:15Z"})
    assert {:ok, ^expected} = DateParser.parse("  >  2026-10-20T08:12:15Z  ")
    assert {:ok, ^expected} = DateParser.parse(["undefined", "2026-10-20T08:12:15Z"])
    assert {:error, :unparseable} = DateParser.parse(["undefined", "not a date"])
  end

  test "rejects invalid timestamps without downgrading them to dates" do
    for value <- [
          "2026-10-20T25:61:00Z",
          "2026-10-20T08:12:60Z",
          "2026-10-20T25:61:00",
          "2026-02-30",
          "2026-13-01",
          "2026-02-30T08:12:15 +02:00",
          "not a date"
        ] do
      assert {:error, :unparseable} = DateParser.parse(value)
    end
  end

  test "rejects partial and malformed fallback parses" do
    for value <- [
          "2026",
          "1700000000",
          "12345",
          "10/2026",
          "10/2026 10:00",
          "Tue, 30 Nov -0001 04:56:02 +0000",
          "31 Feb 2026 04:56:02",
          "Tue, 20 Oct 2026 25:61:00",
          "Tue, 20 Oct 2026 16:01:99",
          "Mon, 32 Oct 2026 16:01:40 GMT",
          "Sat, 20 Oct 2026 16:01:40 GMT junk"
        ] do
      assert {:error, :unparseable} = DateParser.parse(value)
    end
  end

  test "keeps complete US-style slash dates" do
    assert {:ok, ~U[2026-10-20 00:00:00Z]} = DateParser.parse("10/20/2026")
    assert {:ok, ~U[2026-10-20 00:00:00Z]} = DateParser.parse("2026/10/20")
    assert {:ok, ~U[2026-10-15 07:25:00Z]} = DateParser.parse("Thu, 10/15/2026 - 07:25")
  end

  test "uses deterministic RFC short years" do
    cases = [
      {"20 Oct 00 16:01:40", ~U[2000-10-20 16:01:40Z]},
      {"20 Oct 06 16:01:40", ~U[2006-10-20 16:01:40Z]},
      {"Fri, 20 Oct 06 16:01:40 GMT", ~U[2006-10-20 16:01:40Z]},
      {"20 Oct 09 16:01:40", ~U[2009-10-20 16:01:40Z]},
      {"20 Oct 10 16:01:40", ~U[2010-10-20 16:01:40Z]},
      {"20 Oct 49 16:01:40", ~U[2049-10-20 16:01:40Z]},
      {"20 Oct 50 16:01:40", ~U[1950-10-20 16:01:40Z]},
      {"20 Oct 99 16:01:40", ~U[1999-10-20 16:01:40Z]},
      {"20 Oct 125 16:01:40", ~U[2025-10-20 16:01:40Z]},
      {"Oct 20, 06 16:01:40", ~U[2006-10-20 16:01:40Z]},
      {"20 Oct 2026 16:01:40", ~U[2026-10-20 16:01:40Z]},
      {"20 Oct 1906 16:01:40", ~U[1906-10-20 16:01:40Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, ^expected} = DateParser.parse(value)
    end
  end

  test "separates a short year from an explicit offset" do
    assert {:ok, ~U[2006-10-20 14:01:40Z]} =
             DateParser.parse("20 Oct 06 16:01:40 +0200")

    assert {:ok, ~U[2006-10-19 22:00:00Z]} = DateParser.parse("20 Oct 06 +0200")
  end

  test "rejects ambiguous or incomplete short years" do
    for value <- ["20 Oct 6 16:01:40", "20 Oct 12345 16:01:40"] do
      assert {:error, :unparseable} = DateParser.parse(value)
    end
  end

  test "assumes UTC for offset-less ISO timestamps" do
    cases = [
      {"2026-10-20T08:12:15", ~U[2026-10-20 08:12:15Z]},
      {"2026-10-20T08:12:15.999999", ~U[2026-10-20 08:12:15.999999Z]},
      {"-0001-11-30T04:56:02", ~U[-0001-11-30 04:56:02Z]}
    ]

    for {value, expected} <- cases do
      assert {:ok, parsed} = DateParser.parse(value)
      assert parsed == expected
    end

    assert {:error, :missing_timezone} =
             DateParser.parse("2026-10-20T08:12:15", assume_timezone: :reject)

    assert {:ok, ~U[2026-10-20 08:12:15Z]} =
             DateParser.parse("2026-10-20T08:12:15Z", assume_timezone: :reject)

    assert {:ok, ~U[2026-10-20 08:12:15Z]} =
             DateParser.parse("2026-10-20T08:12:15", assume_timezone: :bogus)
  end

  test "parses ISO date-only values as midnight UTC" do
    assert {:ok, ~U[2026-10-20 00:00:00Z]} = DateParser.parse("2026-10-20")
    assert {:ok, ~U[-0001-11-30 00:00:00Z]} = DateParser.parse("-0001-11-30")
    assert {:ok, ~U[2026-10-20 00:00:00Z]} = DateParser.parse("2026-10-20", nil)

    assert {:ok, ~U[2026-10-20 00:00:00Z]} =
             DateParser.parse("2026-10-20", assume_timezone: :reject)

    assert {:error, :date_only} = DateParser.parse("2026-10-20", assume_time: :reject)

    assert {:error, :date_only} =
             DateParser.parse("2026-10-20", assume_time: :reject, assume_timezone: :reject)

    assert {:ok, ~U[2026-10-20 00:00:00Z]} =
             DateParser.parse("2026-10-20", assume_time: :bogus)
  end

  test "identifies genuine time-only values" do
    for value <- ["14:30:00", "14:30", "10:00 PM", "10:00pm"] do
      assert {:error, :time_only} = DateParser.parse(value)
    end

    for value <- ["25:61", "13:00 PM", "24:00"] do
      assert {:error, :unparseable} = DateParser.parse(value)
    end
  end

  test "reports blank and placeholder values" do
    for value <- [nil, "", "   ", %{}, 123] do
      assert {:error, :blank} = DateParser.parse(value)
    end

    for value <- ["undefined", "Invalid Date", "null", "N/A", "-", "0000-00-00"] do
      assert {:error, :placeholder} = DateParser.parse(value)
    end
  end

  test "keeps dates found in the feed corpus" do
    cases = [
      # 1706-planet-perl: timezone-less Atom published value.
      {:atom, %{"published" => "2026-10-12T06:25:24"}, ~U[2026-10-12 06:25:24Z]},
      # 435-core77: item with only an Atom-namespaced updated field.
      {:rss, %{"a10:updated" => "2026-10-20T10:00:00-04:00"}, ~U[2026-10-20 14:00:00Z]},
      # 408-thetruthaboutcars: unusable pubDate falls back to dcterms:modified.
      {:rss,
       %{
         "pubDate" => "Tue, 30 Nov -0001 04:56:02 +0000",
         "dcterms:modified" => "2026-10-12T06:00:22-04:00"
       }, ~U[2026-10-12 10:00:22Z]},
      # 349-archinect: updated date keeps a stray leading ">".
      {:atom, %{"updated" => ">2026-10-20T13:56:19-04:00"}, ~U[2026-10-20 17:56:19Z]}
    ]

    for {format, raw, expected} <- cases do
      assert DateParser.published_at(format, raw) == expected
    end
  end

  test "drops placeholder and time-only dates found in the feed corpus" do
    cases = [
      # 158-libero-quotidiano, 1824-cilium, and 805-blog.
      {:rss, %{"pubDate" => "undefined"}},
      {:rss, %{"pubDate" => "Invalid Date"}},
      {:rss, %{"pubDate" => ""}},
      {:rss, %{"pubDate" => "14:30:00"}},
      {:atom, %{"published" => "14:30:00"}},
      {:rdf, %{"dc:date" => "14:30:00"}}
    ]

    for {format, raw} <- cases do
      assert DateParser.published_at(format, raw) == nil
    end
  end

  test "selects the first usable date candidate per format" do
    cases = [
      {:rss, %{"pubDate" => "not a date", "dc:date" => "2026-10-20T08:12:15Z"},
       ~U[2026-10-20 08:12:15Z]},
      {:atom, %{"published" => "undefined", "updated" => "2026-10-20T09:12:15Z"},
       ~U[2026-10-20 09:12:15Z]},
      {:rdf, %{"dc:date" => "not a date", "dcterms:modified" => "2026-10-20T10:12:15Z"},
       ~U[2026-10-20 10:12:15Z]}
    ]

    for {format, raw, expected} <- cases do
      assert DateParser.published_at(format, raw) == expected
    end
  end

  test "uses candidate field priority" do
    cases = [
      {:rss, %{"pubDate" => "2026-10-20T08:00:00Z", "dc:date" => "2026-10-21T08:00:00Z"}},
      {:atom, %{"published" => "2026-10-20T08:00:00Z", "updated" => "2026-10-21T08:00:00Z"}},
      {:rdf, %{"dc:date" => "2026-10-20T08:00:00Z", "dcterms:modified" => "2026-10-21T08:00:00Z"}}
    ]

    for {format, raw} <- cases do
      assert DateParser.published_at(format, raw) == ~U[2026-10-20 08:00:00Z]
    end
  end

  test "reads legacy and expanded extension date fields" do
    cases = [
      {:rss, %{"dcterms:modified" => "2026-10-20T08:12:15Z"}},
      {:rss, %{"a10:updated" => "2026-10-20T08:12:15Z"}},
      {:atom, %{"dc:date" => "2026-10-20T08:12:15Z"}},
      {:rdf, %{"dcterms:modified" => "2026-10-20T08:12:15Z"}},
      {:rss, %{{@dc, "date"} => "2026-10-20T08:12:15Z"}},
      {:rss, %{{@atom, "updated"} => "2026-10-20T08:12:15Z"}},
      {:atom, %{{@dc, "date"} => "2026-10-20T08:12:15Z"}},
      {:rdf, %{{@dcterms, "modified"} => "2026-10-20T08:12:15Z"}}
    ]

    for {format, raw} <- cases do
      assert DateParser.published_at(format, raw) == ~U[2026-10-20 08:12:15Z]
    end

    raw = %{{@dc, "date"} => "2026-10-20T08:00:00Z", "dc:date" => "2026-10-21T08:00:00Z"}
    assert DateParser.published_at(:rss, raw) == ~U[2026-10-20 08:00:00Z]
    assert DateParser.published_at(:atom, raw) == ~U[2026-10-20 08:00:00Z]
  end

  test "tries repeated values in document order and past invalid fields" do
    assert DateParser.published_at(:rss, %{
             "pubDate" => ["undefined", "2026-10-20T08:12:15Z", "2026-10-21T08:12:15Z"]
           }) == ~U[2026-10-20 08:12:15Z]

    assert DateParser.published_at(:atom, %{
             {@dc, "date"} => ["not a date", "2026-10-20T08:12:15Z"]
           }) == ~U[2026-10-20 08:12:15Z]

    assert DateParser.published_at(:rss, %{
             "pubDate" => ["undefined", "not a date"],
             "dc:date" => "2026-10-20T08:12:15Z"
           }) == ~U[2026-10-20 08:12:15Z]
  end

  test "keeps Atom date parsing behavior through published_at/2" do
    cases = [
      {"published", "2026-10-19T08:12:15-04:00", ~U[2026-10-19 12:12:15Z]},
      {"updated", "2026-10-19T08:12:15-04:00", ~U[2026-10-19 12:12:15Z]},
      {"published", "2026-07-28T00:00:00Z", ~U[2026-07-28 00:00:00Z]},
      {"published", "2026-10-17T17:35:00 +0200", ~U[2026-10-17 15:35:00Z]},
      {"published", "2026-10-19T22:20:14", ~U[2026-10-19 22:20:14Z]}
    ]

    for {field, value, expected} <- cases do
      assert DateParser.published_at(:atom, %{field => value}) == expected
    end

    assert DateParser.published_at(:atom, %{"published" => "not a date"}) == nil
  end

  test "keeps RDF date parsing behavior through published_at/2" do
    cases = [
      {"2026-10-20T21:18:39+09:00", ~U[2026-10-20 12:18:39Z]},
      {"2026-10-20T22:00:00+09:00", ~U[2026-10-20 13:00:00Z]},
      {"Wed, 02 Oct 2002 13:00:00 GMT", ~U[2002-10-02 13:00:00Z]}
    ]

    for {value, expected} <- cases do
      assert DateParser.published_at(:rdf, %{"dc:date" => value}) == expected
    end

    assert DateParser.published_at(:rdf, %{
             "dc:date" => "not a date",
             "dcterms:modified" => "2026-10-21T08:12:15Z"
           }) == ~U[2026-10-21 08:12:15Z]

    assert DateParser.published_at(:rdf, %{"dc:date" => "not a date"}) == nil
  end

  test "keeps RSS date parsing behavior through published_at/2" do
    cases = [
      {"Tue, 20 Oct 2026 16:01:40 +0200", ~U[2026-10-20 14:01:40Z]},
      {"Tue, 20 Oct 2026 16:01:40 -0430", ~U[2026-10-20 20:31:40Z]},
      {"Tue, 20 Oct 2026 16:01:40 +0000", ~U[2026-10-20 16:01:40Z]},
      {"19 Oct, 2026 +0530", ~U[2026-10-18 18:30:00Z]},
      {"Tue, 20 Oct 2026 16:01:40", ~U[2026-10-20 16:01:40Z]},
      {"2026-10-19 22:20:14", ~U[2026-10-19 22:20:14Z]}
    ]

    for {value, expected} <- cases do
      assert DateParser.published_at(:rss, %{"pubDate" => value}) == expected
    end

    assert DateParser.published_at(:rss, %{"pubDate" => "Tue, 20 Oct 2026 16:01:40 +2460"}) ==
             nil

    assert DateParser.published_at(:rss, %{
             "pubDate" => " ",
             "dc:date" => "2026-10-19 22:20:14"
           }) == ~U[2026-10-19 22:20:14Z]
  end

  test "wires each built-in format's dates through DateParser" do
    cases = [
      {:rss,
       """
       <rss version="2.0"><channel>
         <item><title>Dated</title><pubDate>Tue, 20 Oct 2026 16:01:40 +0200</pubDate></item>
         <item><title>Undated</title><pubDate>not a date</pubDate></item>
       </channel></rss>
       """, ~U[2026-10-20 14:01:40Z]},
      {:atom,
       """
       <feed xmlns="http://www.w3.org/2005/Atom">
         <entry><title>Dated</title><published>2026-10-12T06:25:24</published></entry>
         <entry><title>Undated</title><published>not a date</published></entry>
       </feed>
       """, ~U[2026-10-12 06:25:24Z]},
      {:rdf,
       """
       <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"
                xmlns:dc="http://purl.org/dc/elements/1.1/">
         <item><title>Dated</title><dc:date>2026-10-20T21:18:39+09:00</dc:date></item>
         <item><title>Undated</title><dc:date>not a date</dc:date></item>
       </rdf:RDF>
       """, ~U[2026-10-20 12:18:39Z]}
    ]

    for {format, xml, expected} <- cases do
      assert {:ok, %{items: items}} = FeedReader.parse_binary(xml, format: format)
      assert Enum.map(items, & &1.published_at) == [expected, nil]
    end
  end

  test "returns nil when no date candidate is usable" do
    for {format, raw} <- [
          {:rss, %{}},
          {:rss, %{"pubDate" => "", "dc:date" => "undefined"}},
          {:atom, %{"published" => "10:00 PM"}},
          {:rdf, %{"dc:date" => "2026-10-20T25:61:00Z"}}
        ] do
      assert DateParser.published_at(format, raw) == nil
    end

    assert DateParser.published_at(:rss, nil) == nil
  end
end
