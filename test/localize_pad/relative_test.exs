defmodule LocalizePad.RelativeTest do
  use ExUnit.Case, async: true

  alias LocalizePad.{Sheet, Tokenizer}
  alias LocalizePad.Temporal.Relative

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
        :year -> Date.shift(today, year: count)
      end

    {:ok, formatted} = Localize.Date.to_string(date, locale: locale, format: :long)
    formatted
  end

  defp shift_months(date, count) do
    Date.shift(date, month: count)
  end

  # Whether the line is a duration counted from today, before any date is
  # computed from it. The answer alone cannot say: a date and a duration both
  # format as text, and a Japanese sheet explains a bare day field in a
  # sentence of its own.
  defp relative(line) do
    {:ok, tokens} = Tokenizer.tokenize(line, locale: :ja)

    Relative.match(tokens, locale: :ja)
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

  describe "a duration counted from today, written in Japanese" do
    # 前 is "before" and 後 "after", and both follow the duration as English
    # `ago` does. The unit is where this failed: every Japanese unit of time
    # is written in one or two characters — 日, 年, 分, 秒, 時間, 週間, か月 —
    # and the unit index dropped every name shorter than three, which is a
    # rule about alphabetic scripts applied to one where a character is a
    # word. So `3日前` had no unit to be three of and answered `3`.
    test "reads the past and the future" do
      assert answer("3日前", :ja) == expected(-3, :day, :ja)
      assert answer("3日後", :ja) == expected(3, :day, :ja)
    end

    test "counts a unit larger than a day" do
      assert answer("2週間前", :ja) == expected(-2, :week, :ja)
      assert answer("2週間後", :ja) == expected(2, :week, :ja)
      assert answer("2か月前", :ja) == expected(-2, :month, :ja)
      assert answer("1年前", :ja) == expected(-1, :year, :ja)
      assert answer("1年後", :ja) == expected(1, :year, :ja)
    end

    # CLDR records `か月` and a reader types `ヶ月`, with `ヵ月`, `カ月` and `ケ月`
    # all in use and `箇月` the character the small kana stand in for. One
    # word, six spellings, and only CLDR's was a unit.
    test "takes any spelling of the month counter" do
      for counter <- ~w(か ヶ ヵ カ ケ 箇) do
        assert answer("2#{counter}月前", :ja) == expected(-2, :month, :ja)
      end
    end

    # `3日` on its own is the third of the month, and making 日 a unit must not
    # quietly turn it into a duration. The two readings differ by the one
    # character that says which side of today it falls on.
    test "but a day with no direction is a date, not a duration" do
      assert relative("3日") == :error
      assert {:ok, _counted} = relative("3日前")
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
    #
    # A bare March 14 takes whichever year is nearest, so the year is left out
    # of each expectation: it moves with the day the suite runs. None of the
    # spans crosses the end of February either, where a leap year moves the
    # day as well.
    test "a duration with an explicit date is unchanged" do
      assert answer("3 weeks after March 14", :en) =~ "April 4,"
      assert answer("3 weeks before March 24", :en) =~ "March 3,"
      assert answer("until March 14", :en) =~ "March 14,"
    end
  end
end
