defmodule LocalizePad.Almanac.MonthsTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Months
  alias LocalizePad.Sheet

  doctest LocalizePad.Almanac.Months

  test "every locale names all twelve months" do
    for locale <- [:en, :"en-GB", :"en-AU", :de, :fr, :es, :ja] do
      {:ok, %{format: %{wide: months}}} = Localize.Calendar.months(locale)

      for {number, name} <- months do
        assert Months.resolve(name, locale) == {:ok, number}
      end

      assert months |> Map.keys() |> Enum.sort() == Enum.to_list(1..12)
    end
  end

  test "a month may be abbreviated, or take German's genitive" do
    assert Months.resolve("Aug") == {:ok, 8}
    assert Months.resolve("Januars", :de) == {:ok, 1}
  end

  # French `mars` is March, and Spanish `mar` is both March and Tuesday, which
  # is why days and months are asked for apart.
  test "a name that is also a day is still a month" do
    assert Months.resolve("mars", :fr) == {:ok, 3}
    assert Months.resolve("mar", :es) == {:ok, 3}
    assert LocalizePad.Almanac.Weekdays.resolve("mar", :es) == {:ok, 2}
  end

  test "text that names no month is refused, whatever is in it" do
    for name <- ["", "breakfast", <<255, 254>>, String.duplicate("a", 5000)] do
      assert Months.resolve(name, :fr) == :error
    end
  end

  # It was dropped, and the line answered with every Thursday from today.
  test "a recurrence keeps to its month without the accent" do
    [with_accent, without] =
      Sheet.new("chaque jeudi de août\nchaque jeudi de aout", locale: :fr).lines

    assert is_binary(without.formatted)
    assert without.formatted == with_accent.formatted
  end
end
