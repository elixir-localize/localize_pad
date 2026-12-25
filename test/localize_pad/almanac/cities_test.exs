defmodule LocalizePad.Almanac.CitiesTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.{Cities, Zones}

  doctest LocalizePad.Almanac.Cities

  describe "the coordinates" do
    test "come from IANA's own table, to the arc-minute or better" do
      # Chicago's principal city is at 41°51'N 87°39'W in `zone.tab`.
      {:ok, {longitude, latitude}} = Cities.coordinates("America/Chicago")

      assert_in_delta latitude, 41.85, 0.001
      assert_in_delta longitude, -87.65, 0.001
    end

    test "read the seconds where the table gives them" do
      # Tokyo is written `+353916+1394441` — degrees, minutes *and* seconds.
      {:ok, {longitude, latitude}} = Cities.coordinates("Asia/Tokyo")

      assert_in_delta latitude, 35.6544, 0.001
      assert_in_delta longitude, 139.7447, 0.001
    end

    test "carry the sign of both hemispheres" do
      {:ok, {longitude, latitude}} = Cities.coordinates("Pacific/Auckland")

      assert latitude < 0
      assert longitude > 0
    end

    test "cover every zone the sheet can name" do
      # The place vocabulary and the coordinate table are separate data, and a
      # name the sheet accepts but cannot place would refuse with a message
      # about a place the reader typed correctly.
      unplaceable =
        Zones.zones()
        |> Enum.reject(&match?({:ok, _point}, Cities.coordinates(&1)))

      assert unplaceable == []
    end
  end

  describe "the names" do
    test "are read in the reader's language and in English" do
      assert Cities.resolve("Kairo", :de) == {:ok, "Africa/Cairo"}
      assert Cities.resolve("Cairo", :de) == {:ok, "Africa/Cairo"}
      assert Cities.resolve("Kairo", :ja) == :error
    end

    test "reach places the zone names leave out" do
      assert Cities.resolve("Longyearbyen") == {:ok, "Arctic/Longyearbyen"}
      assert Zones.resolve("Longyearbyen") == :error
    end

    test "are refused for anything else, whatever is in it" do
      for name <- ["", "Atlantis", <<255, 254>>, String.duplicate("a", 5000)] do
        assert Cities.resolve(name, :de) == :error
      end
    end
  end

  test "no city is longer than the longest, however it is written" do
    for locale <- [:en, :de, :fr, :es, :ja], zone <- Cities.zones() do
      {:ok, city} = Localize.DateTime.Timezone.exemplar_city(zone, locale)

      for written <- [city, LocalizePad.Name.fold(city)] do
        assert String.length(written) <= Cities.maximum_length(locale)
      end
    end
  end
end
