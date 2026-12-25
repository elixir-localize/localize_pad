defmodule LocalizePad.TimeZoneDatabaseTest do
  @moduledoc """
  The IANA data in `priv/tz`, which `config/config.exs` names and `tz`
  compiles.

  """

  use ExUnit.Case, async: true

  defp offset(date, zone) do
    {:ok, datetime} = DateTime.new(date, ~T[12:00:00], zone)

    datetime.utc_offset + datetime.std_offset
  end

  # Localize's database answers for a fixed offset and asks `tz` for the rest.
  test "every zone calculation asks tz" do
    assert Application.get_env(:elixir, :time_zone_database) == Localize.TimeZoneDatabase
    assert Calendrical.TimeZone.tz_database() == Localize.TimeZoneDatabase
    assert Tempo.time_zone_database() == Localize.TimeZoneDatabase
    assert Localize.TimeZoneDatabase.wrapped() == Tz.TimeZoneDatabase
  end

  test "a fixed offset is a zone" do
    assert offset(~D[2026-07-15], "+05:30") == 19_800
  end

  test "the zones are compiled from the release the configuration names" do
    assert Tz.iana_version() == Application.get_env(:tz, :iana_version)
  end

  # A release of `tz` can bring newer data than ours, and naming a release is
  # what stops it being used. When this fails, move `:iana_version` on.
  test "and it is no older than the data tz brings with it" do
    bundled =
      :tz
      |> Application.app_dir("priv")
      |> File.ls!()
      |> Enum.max()

    assert "tzdata" <> Tz.iana_version() >= bundled
  end

  # Both gave up their clock change in autumn 2026, after the data `tz` 0.28.4
  # brings with it was written. Read from that, each is an hour slow.
  test "Manitoba and Cuba did not put their clocks back in 2026" do
    assert offset(~D[2026-12-25], "America/Winnipeg") == -5 * 3600
    assert offset(~D[2026-12-25], "America/Havana") == -4 * 3600
  end

  # The rules are this application's and the names are Almanac's, so either can
  # be left behind when IANA adds a zone.
  test "every zone Almanac names is one the database knows" do
    named = Almanac.Zones.zones() ++ Almanac.Cities.zones()

    assert Enum.reject(named, &match?({:ok, _now}, DateTime.now(&1))) == []
  end
end
