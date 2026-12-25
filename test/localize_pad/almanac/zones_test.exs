defmodule LocalizePad.Almanac.ZonesTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Zones

  doctest LocalizePad.Almanac.Zones

  test "a name is read in the reader's language and in English" do
    assert Zones.resolve("Tokio", :de) == {:ok, "Asia/Tokyo"}
    assert Zones.resolve("Tokyo", :de) == {:ok, "Asia/Tokyo"}
    assert Zones.resolve("Tokio", :ja) == :error
  end

  test "a name may be typed without its accents, in any case" do
    assert Zones.resolve("Zürich", :de) == {:ok, "Europe/Zurich"}
    assert Zones.resolve("ZURICH", :de) == {:ok, "Europe/Zurich"}
    assert Zones.resolve("reykjavik", :de) == {:ok, "Atlantic/Reykjavik"}
  end

  test "a country with several zones is not one, unless it is written down here" do
    assert Zones.resolve("Vereinigte Staaten", :de) == :error
    assert Zones.resolve("usa", :de) == {:ok, "America/New_York"}
  end

  test "an atom, a string and a language tag name the same locale" do
    {:ok, tag} = Localize.validate_locale("de-AT")

    for locale <- [:de, "de", :"de-AT", tag] do
      assert Zones.resolve("Tokio", locale) == {:ok, "Asia/Tokyo"}
    end
  end

  test "a locale nobody has heard of still reads English" do
    assert Zones.resolve("Sydney", "not a locale") == {:ok, "Australia/Sydney"}
    assert Zones.resolve("Sydney", nil) == {:ok, "Australia/Sydney"}
  end

  test "text that names nothing is refused, whatever is in it" do
    for name <- [
          "",
          " ",
          "breakfast",
          <<255, 254>>,
          "caf" <> <<233>>,
          String.duplicate("a", 5000)
        ] do
      assert Zones.resolve(name, :de) == :error
    end
  end
end
