defmodule LocalizePad.RelativeTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Sheet

  doctest LocalizePad.Temporal.Relative

  defp answer(line, locale) do
    [first] = Sheet.new(line, locale: locale).lines

    first.formatted || first.error
  end

  # Counted from the day the test runs, so the expectation is computed the same
  # way rather than written down.
  defp expected(count, unit, locale) do
    today = Date.utc_today()

    date =
      case unit do
        :day -> Date.add(today, count)
        :week -> Date.add(today, count * 7)
        :month -> shift_months(today, count)
      end

    {:ok, formatted} = Localize.Date.to_string(date, locale: locale, format: :long)
    formatted
  end

  defp shift_months(date, count) do
    Date.shift(date, month: count)
  end

  describe "a duration counted from today" do
    test "reads the future in every locale that writes one" do
      assert answer("in 3 days", :en) == expected(3, :day, :en)
      assert answer("in 3 Tagen", :de) == expected(3, :day, :de)
      assert answer("dans 3 jours", :fr) == expected(3, :day, :fr)
      assert answer("en 3 días", :es) == expected(3, :day, :es)
    end

    test "reads the past in every locale that writes one" do
      assert answer("3 days ago", :en) == expected(-3, :day, :en)
      assert answer("vor 3 Tagen", :de) == expected(-3, :day, :de)
      assert answer("il y a 3 jours", :fr) == expected(-3, :day, :fr)
      assert answer("hace 3 días", :es) == expected(-3, :day, :es)
    end

    test "counts a unit larger than a day" do
      assert answer("in 3 weeks", :en) == expected(3, :week, :en)
      assert answer("3 weeks ago", :en) == expected(-3, :week, :en)
      assert answer("in 2 months", :en) == expected(2, :month, :en)
      assert answer("2 months ago", :en) == expected(-2, :month, :en)
      assert answer("vor 2 Monaten", :de) == expected(-2, :month, :de)
    end
  end

  describe "what is not a date" do
    # `in 3 days` and `in 3 metres` are the same three tokens carrying the same
    # three roles, and only the unit says which is which. Reading the second as
    # a date would be the "3 inch-weeks" bug again with a different answer.
    test "a unit that cannot be counted from today is not counted from today" do
      assert answer("in 3 meters", :en) == {:unexpected, "in"}
      assert answer("in 3 kg", :en) == {:unexpected, "in"}
    end

    test "a duration with no word saying which side of today stays a duration" do
      assert answer("3 days", :en) == "3 days"
      assert answer("3 Tage", :de) == "3 Tage"
    end

    test "a conversion is still a conversion in the locales whose future word is `to`" do
      assert answer("100 km in miles", :en) == "62.137119 miles"
      assert answer("3 Meter in Fuß", :de) == "9,84252 Fuß"
      assert answer("3 metros en pies", :es) == "9,84252 pies"
    end

    # `in` at the end of a line is the unit inch, and the reading it had before
    # this module existed is the reading it keeps.
    test "the keyword at the end of a line is not a direction" do
      assert answer("12 ft + 3 in", :en) == "12.25 feet"
      assert answer("3 in", :en) == "3 inches"
    end
  end

  describe "the phrase that names both ends" do
    # These never went through this module and must not start: they name the
    # date they are counted from, so the parser folds them as infix operators.
    test "a duration with an explicit date is unchanged" do
      assert answer("3 weeks after March 14", :en) == "April 4, 2027"
      assert answer("3 weeks before March 14", :en) == "February 21, 2027"
      assert answer("until March 14", :en) == "March 14, 2027"
    end
  end
end
