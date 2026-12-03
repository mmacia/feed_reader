defmodule FeedReader.DateParserTimeZoneTest do
  # Mutates the global calendar database, so it must not run concurrently.
  use ExUnit.Case, async: false

  alias FeedReader.DateParser
  alias FeedReader.TestSupport.TimeZoneDatabase

  @values ["2026-10-20T10:00:00 IST", "2026-10-20T10:00:00 Asia/Kolkata"]

  test "parsing ignores the active calendar time zone database" do
    original = Calendar.get_time_zone_database()
    on_exit(fn -> Calendar.put_time_zone_database(original) end)

    for database <- [Calendar.UTCOnlyTimeZoneDatabase, TimeZoneDatabase] do
      Calendar.put_time_zone_database(database)

      for value <- @values do
        assert DateParser.parse(value) == {:ok, ~U[2026-10-20 10:00:00Z]}

        assert DateParser.parse(value, assume_timezone: :reject) ==
                 {:error, :missing_timezone}
      end

      assert DateParser.parse("2026-10-20T10:00:00+05:30") ==
               {:ok, ~U[2026-10-20 04:30:00Z]}
    end
  end
end
