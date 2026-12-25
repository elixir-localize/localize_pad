defmodule LocalizePad.Almanac.HourMarkersTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.HourMarkers

  doctest LocalizePad.Almanac.HourMarkers

  test "German and Japanese have a word, and no other language here does" do
    assert HourMarkers.words(:de) == ["Uhr"]
    assert HourMarkers.words(:ja) == ["時"]

    for locale <- [:en, :"en-GB", :"en-AU", :fr, :es] do
      assert HourMarkers.words(locale) == [], "#{locale}"
    end
  end

  test "a locale may be a string or a tag, and need not be one we know" do
    {:ok, tag} = Localize.validate_locale("de-AT")

    assert HourMarkers.words("de-AT") == ["Uhr"]
    assert HourMarkers.words(tag) == ["Uhr"]
    assert HourMarkers.words("not a locale") == []
  end
end
