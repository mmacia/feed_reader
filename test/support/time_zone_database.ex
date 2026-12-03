defmodule FeedReader.TestSupport.TimeZoneDatabase do
  @moduledoc false
  @behaviour Calendar.TimeZoneDatabase

  # Minimal database that resolves UTC and a single IANA zone, so a test can
  # prove parsing does not depend on the active calendar database.
  @periods %{
    "Etc/UTC" => %{utc_offset: 0, std_offset: 0, zone_abbr: "UTC"},
    "Asia/Kolkata" => %{utc_offset: 19_800, std_offset: 0, zone_abbr: "IST"}
  }

  @impl true
  def time_zone_period_from_utc_iso_days(_iso_days, time_zone) do
    case Map.fetch(@periods, time_zone) do
      {:ok, period} -> {:ok, period}
      :error -> {:error, :time_zone_not_found}
    end
  end

  @impl true
  def time_zone_periods_from_wall_datetime(_datetime, time_zone) do
    case Map.fetch(@periods, time_zone) do
      {:ok, period} -> {:ok, period}
      :error -> {:error, :time_zone_not_found}
    end
  end
end
