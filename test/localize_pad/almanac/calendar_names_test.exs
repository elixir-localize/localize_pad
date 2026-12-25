defmodule LocalizePad.Almanac.CalendarNamesTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.CalendarNames

  doctest LocalizePad.Almanac.CalendarNames

  test "every locale's months and days are found in full, wherever they stand" do
    for locale <- [:en, :"en-GB", :"en-AU", :de, :fr, :es, :ja],
        {:ok, %{format: %{wide: names}}} <- [
          Localize.Calendar.months(locale),
          Localize.Calendar.days(locale)
        ],
        {_number, name} <- names,
        String.length(name) >= 3 do
      assert CalendarNames.in?("12 #{name} 2026", locale), "#{name} in #{locale}"
      assert CalendarNames.in?(String.upcase(name), locale), "#{name} in #{locale}"
    end
  end

  test "an abbreviation is found as CLDR writes it" do
    assert CalendarNames.in?("10 Jun")
    assert CalendarNames.in?("10 févr. 2026", :fr)
  end

  # `1月` is two characters, and `Mo` would be found in `Moment`.
  test "a name of one or two characters is not looked for" do
    refute CalendarNames.in?("1月", :ja)
    refute CalendarNames.in?("Mo", :de)
  end

  test "a name is looked for in the reader's language alone" do
    refute CalendarNames.in?("12 juillet", :en)
    assert CalendarNames.in?("12 juillet", :fr)
  end

  test "a locale may be a string or a tag" do
    {:ok, tag} = Localize.validate_locale("de-AT")

    assert CalendarNames.in?("Donnerstag", "de-AT")
    assert CalendarNames.in?("Donnerstag", tag)
  end

  test "text that names neither is refused, whatever is in it" do
    for text <- ["", "breakfast", <<255, 254>>, String.duplicate("a", 5000)] do
      refute CalendarNames.in?(text, :fr)
    end
  end

  test "what is not text holds no name" do
    for junk <- [nil, :"", 7, %{}] do
      refute CalendarNames.in?(junk)
    end
  end
end
