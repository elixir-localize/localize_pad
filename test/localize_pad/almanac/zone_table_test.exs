defmodule LocalizePad.Almanac.ZoneTableTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.ZoneTable

  doctest LocalizePad.Almanac.ZoneTable

  defp table do
    :localize_pad
    |> Application.app_dir("priv/almanac/zone.tab")
    |> File.read!()
  end

  test "the table in priv/almanac is read whole" do
    {:ok, zones} = ZoneTable.parse(table())
    rows = table() |> String.split("\n", trim: true) |> Enum.reject(&(&1 =~ ~r/^#/))

    assert map_size(zones) == length(rows)
    assert zones["America/Chicago"] == {"US", "+415100-0873900"}
  end

  # The rules and the cities are fetched by two tasks, and this fails when only
  # one of them has been run and it matters.
  test "every zone in it is one the time zone database knows" do
    {:ok, zones} = ZoneTable.parse(table())

    unknown =
      Enum.reject(Map.keys(zones), &match?({:ok, _now}, DateTime.now(&1)))

    assert unknown == []
  end

  test "a comment is not read" do
    assert ZoneTable.parse("CA\t+4916-12307\tAmerica/Vancouver\tMST - BC") ==
             ZoneTable.parse("CA\t+4916-12307\tAmerica/Vancouver\tPacific - BC")
  end

  test "what is not a table is refused" do
    assert ZoneTable.parse("") == {:error, :no_rows}
    assert ZoneTable.parse("# only a comment\n") == {:error, :no_rows}

    # `zone1970.tab` has several countries to a row.
    row = "AE,OM,RE,SC,TF\t+2518+05518\tAsia/Dubai\tCrozet"
    assert ZoneTable.parse(row) == {:error, {:malformed_row, row}}
  end
end
