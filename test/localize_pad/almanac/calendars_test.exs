defmodule LocalizePad.Almanac.CalendarsTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Calendars

  doctest LocalizePad.Almanac.Calendars

  # ISO 8601 numbers weeks. It is not another name for a date.
  @not_calendars [:iso8601, :iso8601_alt_variant]

  test "every calendar CLDR names is read by that name, in every locale" do
    for locale <- [:en, :"en-GB", :"en-AU", :de, :fr, :es, :ja] do
      {:ok, %{calendar: names}} =
        Localize.Locale.get(locale, [:locale_display_names, :types])

      for {type, name} <- names, type not in @not_calendars do
        assert {:ok, {calendar, _form}} = Calendars.resolve(name, locale), "#{name} in #{locale}"
        assert Code.ensure_loaded?(calendar)
      end
    end
  end

  test "a name is read with the word for calendar or without it" do
    for {full, short, locale} <- [
          {"Hebrew calendar", "Hebrew", :en},
          {"Hebräischer Kalender", "hebräisch", :de},
          {"calendrier hébreu", "hébreu", :fr},
          {"calendario hebreo", "hebreo", :es}
        ] do
      assert Calendars.resolve(full, locale) == {:ok, {Calendrical.Hebrew, :full}}
      assert Calendars.resolve(short, locale) == {:ok, {Calendrical.Hebrew, :short}}
    end

    assert Calendars.resolve("ユダヤ暦", :ja) == {:ok, {Calendrical.Hebrew, :full}}
  end

  test "a German name is read in every case" do
    for name <- ["jüdischer Kalender", "jüdischen Kalender", "jüdischen Kalenders"] do
      assert Calendars.resolve(name, :de) == {:ok, {Calendrical.Hebrew, :full}}
    end

    assert Calendars.resolve("Indischen Nationalkalender", :de) ==
             {:ok, {Calendrical.Indian, :full}}
  end

  test "Islamic is Umm al-Qura, and the others keep their whole names" do
    for {name, locale} <- [
          {"Islamic", :en},
          {"Hijri", :en},
          {"islamisch", :de},
          {"hégirien", :fr},
          {"islámico", :es},
          {"イスラム暦", :ja}
        ] do
      assert {:ok, {Calendrical.Islamic.UmmAlQura, _form}} = Calendars.resolve(name, locale)
    end

    assert Calendars.resolve("Hijri Calendar (tabular, civil epoch)") ==
             {:ok, {Calendrical.Islamic.Civil, :full}}
  end

  test "English is read everywhere, and no other language is" do
    assert Calendars.resolve("Hebrew", :ja) == {:ok, {Calendrical.Hebrew, :short}}
    assert Calendars.resolve("hébreu", :de) == :error
  end

  test "a name may be typed without its accents" do
    assert Calendars.resolve("hebreu", :fr) == Calendars.resolve("hébreu", :fr)
  end

  test "text that names no calendar is refused, whatever is in it" do
    for name <- ["", "breakfast", "calendar", <<255, 254>>, String.duplicate("a", 5000)] do
      assert Calendars.resolve(name, :fr) == :error
    end
  end
end
