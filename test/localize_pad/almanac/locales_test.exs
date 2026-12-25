defmodule LocalizePad.Almanac.LocalesTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Locales

  doctest LocalizePad.Almanac.Locales

  test "a locale is matched to the one whose names it reads" do
    {:ok, tag} = Localize.validate_locale("de-AT")

    assert Enum.map([:de, "de", :"de-AT", tag], &Locales.id/1) == [:de, :de, :de, :de]
  end

  test "anything else reads English" do
    for junk <- ["not a locale", "", <<255>>, nil, :"", 3, %{}] do
      assert Locales.id(junk) == :en
    end
  end
end
