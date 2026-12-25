defmodule LocalizePad.Almanac.WeekdaysTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Weekdays
  alias LocalizePad.Sheet

  doctest LocalizePad.Almanac.Weekdays

  test "every locale names all seven days" do
    for locale <- [:en, :"en-GB", :"en-AU", :de, :fr, :es, :ja] do
      {:ok, %{format: %{wide: days}}} = Localize.Calendar.days(locale)

      for {number, name} <- days do
        assert Weekdays.resolve(name, locale) == {:ok, number}
      end

      assert days |> Map.keys() |> Enum.sort() == Enum.to_list(1..7)
    end
  end

  test "a day may be abbreviated, or written as several" do
    assert Weekdays.resolve("Mon") == {:ok, 1}
    assert Weekdays.resolve("lundis", :fr) == {:ok, 1}
    assert Weekdays.resolve("montags", :de) == {:ok, 1}
  end

  test "a day may be typed without its accents, in any case" do
    assert Weekdays.resolve("SABADO", :es) == {:ok, 6}
    assert Weekdays.resolve("miércoles", :es) == Weekdays.resolve("miercoles", :es)
  end

  # `month` ends in `th`, and with an ordinal suffix trimmed from it was `mon`.
  test "nothing is trimmed from a word to make it a day" do
    assert Weekdays.resolve("month") == :error
    assert Weekdays.resolve("monday,") == :error
  end

  test "a day is read in the reader's language and no other" do
    assert Weekdays.resolve("Montag", :fr) == :error
    assert Weekdays.resolve("Montag", "de-AT") == {:ok, 1}
  end

  test "text that names no day is refused, whatever is in it" do
    for name <- ["", "breakfast", <<255, 254>>, String.duplicate("a", 5000)] do
      assert Weekdays.resolve(name, :de) == :error
    end
  end

  test "a recurrence finds its day without the accent" do
    [with_accent, without] = Sheet.new("cada miércoles\ncada miercoles", locale: :es).lines

    assert is_binary(without.formatted)
    assert without.formatted == with_accent.formatted
  end
end
