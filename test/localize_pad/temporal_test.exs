defmodule LocalizePad.TemporalTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Sheet
  alias LocalizePad.Temporal
  alias LocalizePad.Temporal.{Scanner, Window}

  doctest LocalizePad.Temporal
  doctest LocalizePad.Temporal.Scanner

  defp answer(source, options \\ []) do
    [line] = Sheet.new(source, Keyword.put_new(options, :locale, :en)).lines
    line.formatted || line.error
  end

  # What the answer column actually displays: an error shows nothing at all.
  defp shown(source, options \\ []) do
    [line] = Sheet.new(source, Keyword.put_new(options, :locale, :en)).lines
    line.formatted
  end

  describe "the shape filter" do
    # This is the safety mechanism for the whole temporal layer. Calendrical
    # will happily parse "2026" as a year and "11" as an hour, so without a
    # filter every number in every sheet would become a date. Each of these is
    # a case where refusing is the right answer.
    test "a bare year is a number, not a date" do
      assert answer("2026 + 1") == "2,027"
    end

    test "a decimal is a number, not a date" do
      assert answer("9.8 * 2") == "19.6"
      assert answer("1234567 + 0.5") == "1,234,567.5"
    end

    test "a division is a division, not a date" do
      assert answer("100 / 5") == "20"
    end

    test "a compound unit is not a date" do
      assert answer("100 kg * 9.8 m/s^2") == "980 kilogram-meter-per-square-second"
    end

    test "an ordinary sum is untouched" do
      assert Scanner.scan("19 + 22", locale: :en) == [{:text, "19 + 22"}]
    end
  end

  describe "an hour written the locale's own way" do
    # `18:00` and `6 PM` were recognised everywhere, because a colon between
    # digits and an ASCII day period are shapes no locale declares. A locale's
    # own spelling of a bare hour was not, so the shape filter never offered
    # it and the line answered with the number — `18 Uhr` was 18 and `午後6時`
    # was 6, which is a wrong answer rather than a refusal.
    test "German and Japanese read the hour, not the number" do
      assert answer("18 Uhr", locale: :de) == "18:00"
      assert answer("9 Uhr", locale: :de) == "09:00"
      assert answer("18時", locale: :ja) == "18:00"
    end

    # `Calendrical.parse/2` read every one of these all along, the day period
    # included; only the gate in front of it was missing.
    test "including the day period in front of it" do
      assert answer("午後6時", locale: :ja) == "18:00"
    end

    # The word comes from CLDR's hour-only patterns per locale, so a locale
    # that spells no marker gets none — English writes `6 PM` and Spanish
    # `18:00`, and both already worked.
    test "while a locale that spells none is unchanged" do
      assert answer("6 PM") == "6:00\u202FPM"
      assert answer("18:00", locale: :es) == "18:00"
    end

    # The digit is what makes it a time. The word standing alone is prose, and
    # claiming it would put a time on every German line that mentions a clock.
    test "but the word alone is not an hour" do
      assert answer("Uhr", locale: :de) == :no_expression
      assert answer("時", locale: :ja) == :no_expression
      assert Scanner.scan("Uhr", locale: :de) == [{:text, "Uhr"}]
    end

    # `18時に` was one word to the scanner and answered 18.
    test "whatever is written after it in Japanese" do
      assert answer("18時に", locale: :ja) == "18:00"
      assert answer("午後6時に会議", locale: :ja) == "18:00"
      assert answer("18:00に夕食", locale: :ja) == "18:00"
      assert answer("3時間", locale: :ja) == "3 時間"
    end

    # Which makes the spelled hour work everywhere a written one does.
    test "and the hour it yields behaves like any other" do
      assert answer("18 Uhr + 3 Stunden", locale: :de) == "21:00"
      assert answer("15. Juni 2026 18 Uhr", locale: :de) == "15.06.2026, 18:00"
    end
  end

  describe "recognising dates" do
    test "a month name with a day" do
      assert [{:temporal, fields, "10 June"}] = Scanner.scan("10 June", locale: :en)
      assert fields.month == 6
      assert fields.day == 10
    end

    test "a fully separated numeric date" do
      assert [{:temporal, _fields, "12/02/1988"}] = Scanner.scan("12/02/1988", locale: :en)
    end

    test "longest match wins, so a weekday prefix joins its date" do
      assert [{:temporal, _fields, "Saturday, May 16, 2026"}] =
               Scanner.scan("Saturday, May 16, 2026", locale: :en)
    end

    test "the rest of the line survives around a claimed date" do
      assert [{:temporal, _fields, "June 12"}, {:text, " + 3 weeks"}] =
               Scanner.scan("June 12 + 3 weeks", locale: :en)
    end

    test "clock times" do
      assert [{:temporal, %{hour: 7, minute: 45}, "7:45am"}, {:text, _rest} | _] =
               Scanner.scan("7:45am - 4:20pm", locale: :en)
    end

    test "dates are read in the sheet's locale, not English" do
      assert [{:temporal, fields, "16.05.2026"}] = Scanner.scan("16.05.2026", locale: :de)
      assert {fields.day, fields.month} == {16, 5}

      assert [{:temporal, fields, "10 juin 2026"}] = Scanner.scan("10 juin 2026", locale: :fr)
      assert {fields.day, fields.month} == {10, 6}
    end
  end

  # Five words of `June 15, 2026 at 6 PM` are a date and time as well, and the
  # line answered six in the morning.
  describe "a date and time longer than the window" do
    test "keeps the end of its time" do
      assert answer("June 15, 2026 at 6 PM") == "Jun 15, 2026, 6:00\u202FPM"
      assert answer("June 15, 2026 at 6:30 p.m.") == "Jun 15, 2026, 6:30\u202FPM"
      assert answer("15. Juni 2026 6 Uhr abends", locale: :de) == "15.06.2026, 18:00"
    end

    test "and takes nothing else" do
      assert answer("June 15, 2026 at 18:00 dinner") == "Jun 15, 2026, 6:00\u202FPM"

      assert [{:temporal, _fields, "June 15, 2026 at 18:00"}, {:text, " dinner"}] =
               Scanner.scan("June 15, 2026 at 18:00 dinner", locale: :en)
    end
  end

  describe "a span between two times on given days" do
    # The times were dropped, so this answered `1 day` and the next `0 seconds`.
    test "is measured to the time" do
      assert answer("June 15 at 18:00 to June 16 at 9:00") == "15 hours"
      assert answer("June 15 at 9:00 to June 15 at 17:00") == "8 hours"
      assert answer("today at 6 PM to tomorrow at 9 AM") == "15 hours"
    end

    test "ends on the same day when only a time ends it, or on the next" do
      assert answer("tomorrow at 9:00 to 17:00") == "8 hours"
      assert answer("tomorrow at 22:00 to 6:00") == "8 hours"
      assert answer("heute um 9 Uhr bis 17 Uhr", locale: :de) == "8 Stunden"
    end

    test "counts days when one end has no time" do
      assert answer("June 15 at 18:00 to June 17") == "2 days"
    end
  end

  describe "both ends of a span belong to the span" do
    # The failure was date-dependent — each end took the year nearest the day
    # the question was asked — so the reference date is pinned here rather
    # than left to whatever day the suite runs on. Asked on 1 November 2026,
    # `from April 12 to June 15` put the April in 2027, as the nearer one, and
    # the June in 2026, and Tempo refused the order.
    test "the end takes its year from the start, not from today" do
      for asked <- [~D[2026-11-01], ~D[2026-12-14]] do
        {:ok, from} =
          Temporal.resolve(%{calendar: Calendar.ISO, month: 4, day: 12}, reference_date: asked)

        {:ok, start} = Tempo.to_date(from)

        {:ok, to} =
          Temporal.resolve_end(%{calendar: Calendar.ISO, month: 6, day: 15}, start,
            reference_date: asked
          )

        assert Tempo.to_date(to) == {:ok, ~D[2027-06-15]}
        assert start == ~D[2027-04-12]
      end
    end

    # The year that puts the end on or after the start, rather than the year
    # nearest it: the nearest April to a June is the one before it.
    test "and that is the first year on or after it" do
      assert Temporal.resolve_end(%{calendar: Calendar.ISO, month: 1, day: 5}, ~D[2026-12-20]) ==
               Temporal.resolve(%{calendar: Calendar.ISO, year: 2027, month: 1, day: 5})

      assert Temporal.resolve_end(%{calendar: Calendar.ISO, month: 4, day: 12}, ~D[2027-06-15]) ==
               Temporal.resolve(%{calendar: Calendar.ISO, year: 2028, month: 4, day: 12})
    end

    test "an end that states its own year keeps it" do
      fields = %{calendar: Calendar.ISO, year: 2026, month: 4, day: 12}

      assert Temporal.resolve_end(fields, ~D[2027-06-15]) == Temporal.resolve(fields)
    end

    # Both shapes reach a different resolver — the workday count keeps the
    # fields in its own slots, the duration goes through the evaluator — so
    # both are asked.
    test "a span reads in the sheet, whichever shape it takes" do
      assert answer("workdays from April 12 to June 15") =~ ~r/^\d+$/
      assert answer("days from April 12 to June 15") =~ "months"
      assert answer("April 12 to June 15") =~ "months"
    end

    test "including one that crosses the turn of the year" do
      assert answer("days from December 20 to January 5") == "15 days"
      assert answer("workdays from November 1 to January 15") =~ ~r/^\d+$/
    end

    # Written-out years say what they mean, so an inverted pair is still
    # refused rather than quietly rearranged.
    test "but a stated pair of years is taken as written" do
      assert answer("workdays from June 15, 2026 to April 12, 2026") == {:interval, :order}
      assert answer("days from June 15, 2026 to April 12, 2026") == {:interval, :order}
    end

    test "and an ordinary conversion is untouched" do
      assert answer("10 metres to feet") =~ "feet"
      assert answer("April 12 + 3 weeks") =~ "May 3"
    end
  end

  describe "a weekday is a constraint, not a component" do
    # Nothing here honours a weekday, so a date that carries one is refused
    # rather than answered without it: `21st Monday` answered with the 21st,
    # which may well be a Wednesday.
    test "a date carrying a weekday is refused" do
      assert Temporal.resolve(%{calendar: Calendar.ISO, day: 21, day_of_week: 1}) ==
               {:error, {:unsupported_temporal, :day_of_week}}

      assert is_nil(shown("21st Monday"))
      assert is_nil(shown("6th Monday"))
      assert is_nil(shown("13th Friday"))
    end

    # A weekday on its own always refused, by carrying no component at all.
    test "as a weekday on its own always was" do
      assert is_nil(shown("Monday"))
    end

    # The forms that do read a weekday are recurrences, matched before a date
    # is built, so they never reach `resolve/2`.
    test "but the recurrences that read one are untouched" do
      assert shown("1st Monday") =~ "dates"
      assert shown("Friday the 13th") =~ "dates"
      assert shown("Monday the 21st") =~ "dates"
    end

    test "and a date with no weekday in it is untouched" do
      assert shown("21st June") =~ "June 21"
    end
  end

  describe "a day of the month written with of" do
    # `1st June` is one run of text the date scanner claims whole. The `of`
    # breaks the run, so the pieces arrive apart and the tokenizer has to put
    # them back together — see `LocalizePad.Tokenizer.join_day_of_month/2`.
    # The claim each of these makes is that the `of` form answers exactly what
    # the form without it already answered, so the year the sheet picks for a
    # bare date is not restated here — that rule has its own tests below.
    test "a written ordinal names the day" do
      assert shown("1st of June") == shown("1st June")
      assert shown("3rd of March") == shown("3 March")
      assert shown("21st of June") == shown("21 June")
      assert shown("1st of June") =~ "June 1"
    end

    # These answered with the bare month before, the day dropped in silence,
    # which is worse than refusing.
    test "and so does a spelled one" do
      assert shown("first of June") == shown("1st June")
      assert shown("fourth of July") == shown("4 July")
    end

    # `second` is a unit of time as well as a position, so it reaches the
    # tokenizer classified as a unit and the surface form is what is read.
    test "including one that is also a unit of time" do
      assert shown("second of June") == shown("2 June")
    end

    test "a leading article and a trailing year both survive" do
      assert shown("the 1st of June") == shown("1st June")
      assert shown("1st of June 2027") == shown("1 June 2027")
    end

    # `last` is -1, counted from the end of the month rather than from its
    # start. The value keeps the -1, because Tempo models the last day of a
    # month directly; only the year choice needs the day named, and it is
    # named per candidate year so the nearest one is measured truly.
    test "the last day of the month is a day too" do
      assert shown("last of June") == shown("30th of June")
      assert shown("the last of June") == shown("30th of June")
    end

    # Each of these picks a different year, and each has to land where the
    # named day lands. Without naming the day per candidate, every year looks
    # invalid and the choice falls back to this one.
    test "and it picks the year the named day would" do
      for {last, named} <- [
            {"last of January", "31st of January"},
            {"last of March", "31st of March"},
            {"last of June", "30th of June"},
            {"last of December", "31st of December"}
          ] do
        assert shown(last) == shown(named)
      end
    end

    # February has no one named day to compare with, since its last day
    # depends on the year picked, so its reference is pinned instead.
    test "including February, whose last day the year decides" do
      for {reference, last} <- [
            {~D[2026-12-22], ~D[2027-02-28]},
            {~D[2027-12-22], ~D[2028-02-29]}
          ] do
        {:ok, tempo} = Temporal.resolve(%{month: 2, day: -1}, reference_date: reference)

        assert Tempo.to_date(tempo) == {:ok, last}
      end
    end

    test "February is what proves the year is taken" do
      assert shown("last of February 2027") =~ "February 28"
      assert shown("last of February 2028") =~ "February 29"
    end

    # The day has to be a day: one to thirty-one or the last, and a month long
    # enough to hold it.
    test "but a number that is no day is not one" do
      assert is_nil(shown("32nd of June"))
      assert is_nil(shown("0th of June"))
      assert is_nil(shown("31st of June"))
      assert is_nil(shown("31st June"))
    end

    # The same `of` carries a percentage, a tax and a recurrence, and none of
    # them is a date.
    test "the other readings of the word are untouched" do
      assert answer("20% of 50") == "10"
      assert shown("4th Thursday of November") =~ "Nov"
      # A week is the reader's and not the calendar's, so it is not a period a
      # day is counted inside — `last day of the month` is a date and `last
      # day of the week` is prose. See `@periods` in `LocalizePad.Tokenizer`.
      assert is_nil(shown("last day of the week"))
    end
  end

  describe "a day inside a period" do
    # `last day of June` refused outright, the `day` between the position and
    # the `of` read as a quantity rather than as the noun the position counts,
    # while `last of June` answered the 30th. The two are the same date.
    test "reads the same as the position on its own" do
      assert shown("last day of June") == shown("last of June")
      assert shown("first day of June") == shown("first of June")
      assert shown("21st day of June") == shown("21st of June")
    end

    # Counted from the period's first day forwards and from its last day
    # backwards, so `last` is the last day whatever the period's length.
    test "counted from either end of the period" do
      reference = ~D[2026-12-16]

      assert day_in_period({:month, 0}, -1, reference) == "December 31, 2026"
      assert day_in_period({:month, 0}, 1, reference) == "December 1, 2026"
      assert day_in_period({:month, 1}, -1, reference) == "January 31, 2027"
      assert day_in_period({:month, -1}, -1, reference) == "November 30, 2026"

      assert day_in_period({:year, 0}, 1, reference) == "January 1, 2026"
      assert day_in_period({:year, 0}, -1, reference) == "December 31, 2026"
      assert day_in_period({:year, 1}, 21, reference) == "January 21, 2027"

      assert day_in_period({:quarter, 0}, 1, reference) == "October 1, 2026"
      assert day_in_period({:quarter, 0}, -1, reference) == "December 31, 2026"
      assert day_in_period({:quarter, 1}, 1, reference) == "January 1, 2027"
    end

    # February is what proves the period's own length is read rather than the
    # reference month's.
    test "and the period's length is the period's own" do
      assert day_in_period({:month, 0}, -1, ~D[2027-02-14]) == "February 28, 2027"
      assert day_in_period({:month, 0}, -1, ~D[2028-02-14]) == "February 29, 2028"
      assert day_in_period({:month, -1}, -1, ~D[2028-03-14]) == "February 29, 2028"
    end

    # The month too short to hold the day is refused rather than clamped to
    # its last one, as `31st of June` is.
    test "and a day the period cannot hold is refused" do
      assert Temporal.resolve({:period_day, {:month, 0}, 31}, reference_date: ~D[2026-11-10]) ==
               {:error, {:no_such_day, 31}}

      assert day_in_period({:month, 0}, 31, ~D[2026-12-10]) == "December 31, 2026"
    end

    test "the whole phrase answers end to end" do
      assert shown("last day of the month") == shown("last of this month")
      assert shown("first day of next month") != nil
      assert shown("last day of February 2028") =~ "February 29"
    end

    # A quarter shifts by three months, so it must answer the same whichever
    # of its own three months the reader asks from.
    test "and a quarter answers the same from any month inside it" do
      for reference <- [~D[2026-10-01], ~D[2026-11-15], ~D[2026-12-31]] do
        assert day_in_period({:quarter, 0}, -1, reference) == "December 31, 2026"
        assert day_in_period({:quarter, 0}, 1, reference) == "October 1, 2026"
      end
    end

    defp day_in_period(period, day, reference) do
      {:ok, tempo} = Temporal.resolve({:period_day, period, day}, reference_date: reference)
      {:ok, string} = Temporal.format(tempo, locale: :en)

      string
    end
  end

  describe "a date written the CJK way" do
    # 年 is "year", 月 "month", 日 "day", and a Japanese line writes no spaces
    # around them. The candidate span has to be carved out of the run before
    # anything can parse it.
    test "stands alone" do
      assert [{:temporal, fields, "2026年6月21日"}] = Scanner.scan("2026年6月21日", locale: :ja)
      assert {fields.year, fields.month, fields.day} == {2026, 6, 21}
    end

    test "is found after a word written in kanji" do
      # The candidate must begin at the digit. It once began at the last kanji
      # of the word before — `東京 2026年6月21日` was carved whole and
      # `日の出2026年6月21日` as `出2026年6月21日` — and a span starting
      # mid-word parses as nothing, so the date was dropped and its digits
      # went on to be read as arithmetic.
      assert [{:text, "東京 "}, {:temporal, fields, "2026年6月21日"}] =
               Scanner.scan("東京 2026年6月21日", locale: :ja)

      assert {fields.year, fields.month, fields.day} == {2026, 6, 21}

      assert [{:text, "日の出"}, {:temporal, _fields, "2026年6月21日"}] =
               Scanner.scan("日の出2026年6月21日", locale: :ja)

      assert [{:text, "東京の日の出 "}, {:temporal, _fields, "2026年6月21日"}] =
               Scanner.scan("東京の日の出 2026年6月21日", locale: :ja)
    end

    test "names its era, and the era decides the year" do
      # Reiwa 8 is 2026. The era name is left outside the candidate and the
      # window is widened back across it, which is the only way `parse_era/3`
      # is ever reached.
      assert [{:temporal, fields, "令和8年7月3日"}] = Scanner.scan("令和8年7月3日", locale: :ja)
      assert {fields.year, fields.month, fields.day} == {2026, 7, 3}
      assert fields.calendar == Calendrical.Japanese

      # Heisei 31 ended on 30 April 2019, its last day.
      assert [{:temporal, fields, "平成31年4月30日"}] = Scanner.scan("平成31年4月30日", locale: :ja)
      assert {fields.year, fields.month, fields.day} == {2019, 4, 30}
    end

    test "is still a date with a question after it" do
      # `令和8年7月3日は平日` is a date *and* a question, which is why the span
      # is carved rather than the whole run offered to the parser.
      assert [{:temporal, _fields, "令和8年7月3日"}, {:text, "は平日"}] =
               Scanner.scan("令和8年7月3日は平日", locale: :ja)
    end

    test "but a year with no era is not a Japanese year" do
      # `8年7月3日` is year 8, and nothing here should quietly make it 2026.
      assert [{:temporal, fields, "8年7月3日"}] = Scanner.scan("8年7月3日", locale: :ja)
      assert fields.year == 8
    end
  end

  describe "the missing year" do
    # Soulver's rule, and ours: a date with no year means whichever adjacent
    # year puts it nearest to today. These use a fixed reference so the suite
    # does not change answers depending on the day it runs.
    test "a month just ahead means next year when it is closer" do
      {:ok, tempo} =
        Temporal.resolve(%{month: 1, day: 12}, reference_date: ~D[2019-12-05])

      assert Tempo.to_date(tempo) == {:ok, ~D[2020-01-12]}
    end

    test "a month just behind means this year when it is closer" do
      {:ok, tempo} =
        Temporal.resolve(%{month: 11, day: 1}, reference_date: ~D[2019-12-05])

      assert Tempo.to_date(tempo) == {:ok, ~D[2019-11-01]}
    end

    test "a stated year is left alone" do
      {:ok, tempo} =
        Temporal.resolve(%{year: 1988, month: 2, day: 12}, reference_date: ~D[2026-08-15])

      assert Tempo.to_date(tempo) == {:ok, ~D[1988-02-12]}
    end
  end

  describe "date arithmetic" do
    test "adding a duration to a date" do
      assert answer("June 12, 2026 + 3 weeks") == "July 3, 2026"
    end

    test "subtracting a duration from a date" do
      assert answer("April 1, 2019 - 3 months") == "January 1, 2019"
    end

    test "the span between two dates is a duration, not an instant" do
      assert answer("January 10, 2027 - February 5, 2027") == "26 days"
    end

    test "durations come from the unit engine, so any calendar unit works" do
      assert answer("June 12, 2026 + 2 days") == "June 14, 2026"
      assert answer("June 12, 2026 + 1 year") == "June 12, 2027"
      assert answer("June 12, 2026 + 2 months") == "August 12, 2026"
    end

    test "a word Unity does not alias stays prose" do
      # Unrecognised words are noise, and that rule is what makes
      # `19 + 22 for 2 people` an answer rather than an error.
      assert answer("120 * 3 people") == "360"
      assert answer("120 * 3 sticks") == "360"
    end

    test "a word that is a unit and also ordinary English is read per line" do
      # Unity carries a `night` unit and a `cup`, and is right to: `2 cups to
      # mL` is a real conversion. But these are also words people write, and in
      # a line that converts nothing the unit reading produced `360 nights`
      # from a hotel bill.
      #
      # The vocabulary is still Unity's — nothing here removes a word from it.
      # What this decides is which *reading* a given line wants, the same
      # judgement the tokenizer already makes for `in` the keyword against `in`
      # the inch. See `LocalizePad.Units.everyday?/1`.
      assert answer("120 * 3 nights") == "360"
      assert answer("2 cups") == "2"

      # And the unit reading is still there for the lines that ask for it.
      assert answer("2 cups to mL") == "473.176473 milliliters"
    end

    test "a non-calendar quantity cannot shift a date" do
      assert {:not_a_calendar_unit, "meter"} = answer("June 12, 2026 + 3 meters")
    end
  end

  describe "relative phrasing" do
    # "3 weeks after March 14" states the duration first and the date second,
    # the reverse of "March 14 + 3 weeks". Both reach the same code path.
    test "after" do
      assert answer("3 weeks after March 14, 2019") == "April 4, 2019"
    end

    test "before" do
      assert answer("28 days before March 12, 2026") == "February 12, 2026"
    end
  end

  describe "localized rendering" do
    test "a date is written in the sheet's locale" do
      assert answer("June 15, 2026", locale: :en) == "June 15, 2026"
      assert answer("15.06.2026", locale: :de) == "15. Juni 2026"
      assert answer("15 juin 2026", locale: :fr) == "15 juin 2026"
    end

    test "a duration is written in the sheet's locale" do
      assert answer("January 10, 2027 - February 5, 2027", locale: :en) == "26 days"
      assert answer("10.01.2027 - 05.02.2027", locale: :de) == "26 Tage"
    end
  end

  describe "deictic dates" do
    test "today, tomorrow and yesterday resolve against the present" do
      today = Date.utc_today()

      assert answer("today") == expected_date(today)
      assert answer("tomorrow") == expected_date(Date.add(today, 1))
      assert answer("yesterday") == expected_date(Date.add(today, -1))
    end

    test "a deictic date takes part in arithmetic like any other" do
      expected = Date.utc_today() |> Date.add(21) |> expected_date()

      assert answer("today + 3 weeks") == expected
    end

    test "and `now` is rendered in the reader's locale, not explained in English" do
      # `now` carries a date and a clock time and converts to none of Tempo's
      # Elixir targets, because a value resolved to the minute is an interval.
      # It used to fall through to the branch that explains a masked or
      # qualified value, which answers in English whatever the sheet is written
      # in — `jetzt` read `August 17, 2026 at 01:15.` on a German sheet.
      # Every CLDR datetime pattern leads with the day or the year and joins the
      # parts with a separator; none of them says `at`, and none ends in a full
      # stop. Both are signatures of the explanation this used to fall into.
      for {locale, word} <- [{:de, "jetzt"}, {:fr, "maintenant"}, {:ja, "今"}] do
        formatted = answer(word, locale: locale)

        refute formatted =~ " at "
        refute String.ends_with?(formatted, ".")
        assert formatted =~ ~r/^\d/
      end
    end

    test "and it says no more than it knows" do
      # Tempo records no second, so the answer must not show one.
      refute answer("now") =~ ~r/:\d\d:\d\d/
    end

    defp expected_date(date) do
      {:ok, formatted} = Localize.Date.to_string(date, locale: :en, format: :long)
      formatted
    end
  end

  describe "a period named relative to today" do
    # CLDR names a month, a year and a quarter relative to today for every
    # locale, in the same `date_fields` the day names come from, so nothing is
    # written here per locale. All nine answered `:no_expression` before, in
    # every locale, and `this month` is the one a notepad is asked for most.
    test "a month, a year and a quarter each answer the period they name" do
      today = Date.utc_today()

      assert answer("this month") == expected_period(:month, today)
      assert answer("this year") == expected_period(:year, today)
      assert answer("this quarter") == expected_period(:quarter, today)
    end

    # The phrase is two or three words in every locale but Japanese, which
    # writes it as one, so the words are rejoined before classification. Each
    # of these answers the same month, written the locale's own way.
    test "in the words the locale itself uses" do
      phrases = [
        {:en, "this month"},
        {:de, "diesen Monat"},
        {:fr, "ce mois-ci"},
        {:es, "este mes"},
        {:ja, "今月"}
      ]

      today = Date.utc_today()

      for {locale, phrase} <- phrases do
        assert answer(phrase, locale: locale) == expected_period(:month, today, locale)
      end
    end

    # Pinned against a reference date, because the end-to-end answers above
    # build their expectation the same way the code does. December is the
    # month and the quarter that cross a year boundary, so one offset of each
    # lands in 2027.
    test "counted from the reference date, across the turn of the year" do
      reference = ~D[2026-12-16]

      assert formatted({:month, -1}, reference) == "November 2026"
      assert formatted({:month, 0}, reference) == "December 2026"
      assert formatted({:month, 1}, reference) == "January 2027"

      assert formatted({:year, -1}, reference) == "2025"
      assert formatted({:year, 0}, reference) == "2026"
      assert formatted({:year, 1}, reference) == "2027"

      assert formatted({:quarter, -1}, reference) == "Q3 2026"
      assert formatted({:quarter, 0}, reference) == "Q4 2026"
      assert formatted({:quarter, 1}, reference) == "Q1 2027"
    end

    # A quarter shifts by three months, so it must answer the same whichever
    # of its own three months the reader asks from.
    test "and a quarter answers the same from any month inside it" do
      for reference <- [~D[2026-10-01], ~D[2026-11-15], ~D[2026-12-31]] do
        assert formatted({:quarter, 0}, reference) == "Q4 2026"
        assert formatted({:quarter, 1}, reference) == "Q1 2027"
        assert formatted({:quarter, -1}, reference) == "Q3 2026"
      end
    end

    test "and takes part in arithmetic like any other date" do
      two_months_on = Date.shift(Date.utc_today(), month: 2)
      two_years_on = Date.shift(Date.utc_today(), year: 2)

      assert answer("next month + 1 month") == expected_period(:month, two_months_on)
      assert answer("this year + 2 years") == expected_period(:year, two_years_on)
    end

    # The words are ordinary ones on their own, so the phrase must not be
    # taken out of a line that is asking something else.
    test "without taking the period out of a line that needed it" do
      assert answer("every month") =~ "dates"
      refute answer("last June") == answer("last month")

      # The day and the month are the claim here: the line still reads as a
      # date in June rather than as a day inside a period. The year is left
      # out because a bare June takes whichever year is nearest, which moves
      # with the day the suite runs. The rule itself is tested against a
      # pinned reference in `describe "the missing year"`.
      assert answer("last of June") =~ "June 30,"
    end

    defp formatted(deictic, reference) do
      {:ok, tempo} = Temporal.resolve({:deictic, deictic}, reference_date: reference)
      {:ok, string} = Temporal.format(tempo, locale: :en)

      string
    end

    defp expected_period(period, date, locale \\ :en) do
      skeleton = %{month: :yMMMM, year: :y, quarter: :yQQQ}
      {:ok, formatted} = Localize.Date.to_string(date, locale: locale, format: skeleton[period])

      formatted
    end
  end

  describe "a value written to a period" do
    # These had no rendering at all: a value with no day converts to none of
    # Tempo's Elixir types, so it fell through to the branch that explains a
    # masked or qualified value — whose prose is English whatever the sheet is
    # written in. `Juni 2026` answered "A value written to the month: Jun 1 –
    # 30, 2026." on a German sheet.
    test "a month renders in the locale, not as English prose" do
      answers = [
        {:en, "June 2026", "June 2026"},
        {:de, "Juni 2026", "Juni 2026"},
        {:fr, "juin 2026", "juin 2026"},
        {:es, "junio de 2026", "junio de 2026"},
        {:ja, "2026年6月", "2026年6月"}
      ]

      for {locale, written, expected} <- answers do
        assert answer(written, locale: locale) == expected
      end
    end

    test "and the arithmetic on it renders the same way" do
      assert answer("June 2026 + 1 month") == "July 2026"
      assert answer("Juni 2026 + 1 Monat", locale: :de) == "Juli 2026"
    end

    # A quarter used to be refused outright, for want of anywhere to show it.
    test "a quarter is a quarter, and names itself" do
      assert answer("Q4 2026") == "Q4 2026"
      assert answer("Q4 2026", locale: :de) == "Q4 2026"
      assert answer("Q4 2026 + 3 months") == "Q1 2027"
    end
  end

  describe "clock-time spans" do
    # Soulver's own documentation concedes the minus sign is ambiguous with
    # clock times — most people read `5pm - 7pm` as a range and `5pm - 2pm` as
    # a subtraction. Measuring the gap makes both readings agree, so that is
    # what both `to` and `-` do here.
    test "a span written with 'to'" do
      assert answer("7:30 to 20:45") == "13 hours, 15 minutes"
      assert answer("9:45 am to 6:35 pm") == "8 hours, 50 minutes"
    end

    test "a span written with a minus sign" do
      assert answer("5pm - 7pm") == "2 hours"
    end

    test "a second time earlier on the clock means the following day" do
      # Rather than eleven hours in the negative direction.
      assert answer("4pm to 3am") == "11 hours"
    end

    test "spans are rendered in the sheet's locale" do
      assert answer("7:30 bis 20:45", locale: :de) == "13 Stunden, 15 Minuten"
    end
  end

  describe "time zones" do
    # These assert the *offset arithmetic* rather than a literal clock face,
    # because the answer depends on which side of a daylight-saving boundary
    # the suite runs on. Comparing against a freshly computed conversion keeps
    # the test honest all year round.
    defp converted(time, from_zone, to_zone) do
      {:ok, datetime} = DateTime.new(Date.utc_today(), time, from_zone)
      {:ok, shifted} = DateTime.shift_zone(datetime, to_zone)

      {:ok, formatted} =
        Localize.Time.to_string(DateTime.to_time(shifted), locale: :en, format: :short)

      formatted
    end

    test "a city to a city" do
      assert answer("6pm Sydney in Chicago") ==
               converted(~T[18:00:00], "Australia/Sydney", "America/Chicago")
    end

    test "a multi-word city name" do
      assert answer("9am New York in London") ==
               converted(~T[09:00:00], "America/New_York", "Europe/London")
    end

    test "an airport code, and a country standing for its capital" do
      assert answer("7:30am LAX in Japan") ==
               converted(~T[07:30:00], "America/Los_Angeles", "Asia/Tokyo")
    end

    test "a zone abbreviation, resolved by Calendrical rather than our table" do
      assert answer("2am PST to GMT") ==
               converted(~T[02:00:00], "America/Los_Angeles", "Etc/GMT")
    end

    test "a city name in ordinary prose is not a clock reading" do
      # The whole reason zones are never standalone values. Were they, every
      # note mentioning a city would sprout a time in the margin. What matters
      # is that no answer is *shown* — whether the line records a `:bare_zone`
      # error along the way is an internal detail.
      assert shown("flight to Paris") == nil
      assert shown("meeting in London next week") == nil
      assert shown("Paris") == nil
    end

    test "a time with no source zone cannot be converted" do
      # `6pm in Chicago` leaves out where 6pm *is*. Guessing the reader's own
      # zone would give a different answer for every reader.
      assert answer("6pm in Chicago") == :zone_without_source
    end
  end

  describe "overlapping windows" do
    doctest LocalizePad.Temporal.Window

    # The question a distributed team actually has, and the one no notepad
    # calculator has answered. Asserted against freshly computed conversions so
    # the suite is right on both sides of a daylight-saving boundary.
    defp overlap_hours(from_zone, to_zone) do
      {:ok, left} = Window.new(~T[09:00:00], ~T[17:00:00], zone: from_zone)
      {:ok, right} = Window.new(~T[09:00:00], ~T[17:00:00], zone: to_zone)

      left |> Window.intersect(right) |> Window.hours()
    end

    test "two cities that share part of a working day" do
      expected = overlap_hours("Europe/London", "America/New_York")

      assert expected > 0

      assert answer("9am to 5pm London and 9am to 5pm New York") ==
               expected |> trunc() |> then(&"#{&1} hours")
    end

    test "two cities that share none of it" do
      assert overlap_hours("Europe/London", "Asia/Tokyo") == 0.0
      assert answer("9am to 5pm London and 9am to 5pm Tokyo") == "no overlap"
      assert answer("9am to 5pm New York and 9am to 5pm Tokyo") == "no overlap"
    end

    test "an empty overlap says so rather than reading as zero" do
      # "0 hours" is too easily read as a rounding artefact. The question is
      # whether they ever meet, and the answer is no.
      assert answer("9am to 5pm London and 9am to 5pm Tokyo") == "no overlap"
    end

    test "a clock span still renders as its length" do
      # A span is now an interval internally, so that endpoints survive for
      # set operations. Nothing about the familiar answer changes.
      assert answer("7:30 to 20:45") == "13 hours, 15 minutes"
      assert answer("4pm to 3am") == "11 hours"
      assert answer("5pm - 7pm") == "2 hours"
    end

    test "a zone re-reads the wall clock rather than shifting the instants" do
      # 9am London moved to New York is New York's 9am, not 4am.
      {:ok, window} = Window.new(~T[09:00:00], ~T[17:00:00], zone: "Europe/London")
      {:ok, moved} = Window.in_zone(window, "America/New_York")

      assert moved.from |> DateTime.to_time() == ~T[09:00:00]
      assert moved.from.time_zone == "America/New_York"
    end
  end

  describe "workdays follow the reader's working week" do
    # The clearest single case of the two halves of the product being the same
    # thing. Soulver hardcodes Monday to Friday; CLDR knows better, Tempo reads
    # it, and the territory comes from the sheet's own locale.
    # `en-SA` rather than `ar-SA`, and an ISO date rather than a US-formatted
    # one, because the sheet text here is English: the tag should say so, and
    # the date should be the one form every English territory reads alike.
    # `August 21, 2026` is not — an `en-SA` reader writes `21 August 2026`, and
    # asking them to read the American order to prove a point about their
    # working week would be testing the wrong thing.
    test "Friday is a workday in the US and not in Saudi Arabia" do
      assert answer("is 2026-08-21 a workday", locale: :en) == "yes"
      assert answer("is 2026-08-21 a workday", locale: "en-SA") == "no"
    end

    test "Sunday is the mirror image" do
      assert answer("is 2026-08-23 a workday", locale: :en) == "no"
      assert answer("is 2026-08-23 a workday", locale: "en-SA") == "yes"
    end

    test "a question about something that is not a day is refused, not raised" do
      # `Tempo.workday?/2` raises on anything coarser than a day, and this sits
      # on the render path — a line somebody could plausibly type must not be
      # able to take the page down.
      assert answer("is August 2026 a workday", locale: :en) == :not_a_day
    end

    test "counting working days between two dates" do
      assert answer("workdays from April 12, 2026 to June 15, 2026") == "46"
    end

    test "shifting a date by working days skips the weekend" do
      # A Thursday plus two working days is the following Monday.
      assert answer("December 24, 2026 + 2 workdays") == "December 28, 2026"
    end

    # `every workday until June` reads the same words as a question about one
    # day, and this module was asked first: it took the line and answered
    # `:not_a_day`, June being a month, where the reader had asked how often.
    test "a line that says how often is the recurrence's, not a question" do
      assert answer("every workday until June") =~ "dates"
      assert answer("every workday") =~ "dates"
    end

    # Nothing in these says how often, so they stay this module's.
    test "while a workday question with no marker still is one" do
      assert answer("is 2026-08-21 a workday", locale: :en) == "yes"
      assert answer("workdays from April 12, 2026 to June 15, 2026") == "46"
    end

    test "naming the weekday, asked in the sheet's own language" do
      # The question is asked in each language, not only answered in it. The
      # English phrasing used to work under `:de` because the matcher's
      # vocabulary was hardcoded English; that was the same defect as a German
      # sheet accepting `per`, and it is gone.
      assert answer("day of the week on January 24, 1984", locale: :en) == "Tuesday"
      assert answer("welcher Wochentag ist der 24.01.1984", locale: :de) == "Dienstag"
      assert answer("quel jour de la semaine est le 24/01/1984", locale: :fr) == "mardi"
      assert answer("qué día de la semana es el 24/01/1984", locale: :es) == "martes"
    end

    test "workday questions are asked in the sheet's own language too" do
      # German distinguishes these and so does the lexicon: `Werktag` is a
      # working day, `Wochentag` a day of the week. Flattening them would
      # answer the wrong one of the two questions.
      assert answer("ist der 3. Juli 2026 ein Werktag", locale: :de) == "ja"
      assert answer("3 Werktage nach dem 24. Dezember 2026", locale: :de) == "29. Dezember 2026"
      assert answer("3 Werktage vor dem 24. Dezember 2026", locale: :de) == "21. Dezember 2026"

      assert answer("le 3 juillet 2026 est-il un jour ouvrable", locale: :fr) == "oui"
      assert answer("es el 3 de julio de 2026 un día laborable", locale: :es) == "sí"
    end

    test "an English workday phrase is not a German one" do
      # `workday` is not a German word, so a German sheet reads it as prose.
      refute answer("is 3 July 2026 a workday", locale: :de) == "ja"
    end

    test "public holidays are not counted yet" do
      # Soulver answers December 30 here, because it treats Christmas as a
      # holiday. Ours answers December 28: a workday is currently a non-weekend
      # day, and holidays arrive with the `.ics` work.
      refute answer("December 24, 2026 + 2 workdays") == "December 30, 2026"
    end
  end

  describe "the same date, named by another calendar" do
    doctest LocalizePad.Temporal.Calendars

    test "converting out of Gregorian" do
      assert answer("2026-06-15 in Hebrew") == "30 Sivan 5786"
      assert answer("2026-06-15 in Coptic") == "Paona 8, 1742 AM"
      assert answer("June 15, 2026 in Julian") == "June 2, 2026"
    end

    test "every calendar that has a name can be converted to" do
      for name <-
            ~w(gregorian buddhist chinese coptic ethiopic hebrew indian japanese julian persian jalali roc minguo) do
        {:ok, {calendar, _form}} = LocalizePad.Almanac.Calendars.resolve(name)

        assert {:ok, %Date{calendar: ^calendar}} =
                 LocalizePad.Temporal.Calendars.convert(~D[2026-06-15], calendar)

        assert is_binary(answer("2026-06-15 in #{name}")), name
      end

      assert answer("2026-06-15 in Minguo") =~ "115"
    end

    test "the answer is localized, not transliterated" do
      # CLDR has patterns per calendar, so a Japanese date on a Japanese sheet
      # gets its imperial era and Japanese numerals.
      # Written with the Japanese conversion arrow, because `in` is not a
      # Japanese word and a sheet in Japanese is read in Japanese.
      assert answer("2026-06-15 → Japanese", locale: :ja) == "令和8年6月15日"
      assert answer("2026-06-15 in Buddhist", locale: :th) =~ "2569"
    end

    test "a calendar name in prose is not a conversion" do
      # `Chinese`, `Indian` and `Japanese` are ordinary words. A note
      # mentioning one must not sprout a date in the margin — the same rule
      # that keeps `flight to Paris` from becoming a clock reading.
      assert shown("trip to Chinese restaurant") == nil
      assert shown("Hebrew") == nil
    end

    test "an out-of-range conversion is reported, not raised" do
      # Several calendars are astronomically computed and reject dates outside
      # the installed ephemeris by raising. The render path catches it.
      assert {:error, %Calendrical.UnsupportedDateRangeError{}} =
               LocalizePad.Temporal.Calendars.convert(
                 Date.new!(100_000, 1, 1),
                 Calendrical.Persian
               )
    end
  end

  describe "dates that are not precise" do
    doctest LocalizePad.Temporal.Uncertain

    # Historians and archivists write dates like this constantly, and every
    # calculator makes them convert to something precise first — which is
    # exactly the information they are trying not to assert.
    test "a decade is a masked year" do
      assert answer("the 1560s") ==
               "A value with unspecified digits, some one of the values they allow, written to the year: 1560 – 1569."

      assert answer("the 1990s") ==
               "A value with unspecified digits, some one of the values they allow, written to the year: 1990 – 1999."
    end

    test "an approximation keeps its qualification" do
      assert answer("circa 2022") == "A value written to the year: 2022. Approximate."

      assert answer("circa 600 BCE") ==
               "A value written to the year: 601 BC. Approximate."
    end

    test "a plain year is still a number" do
      assert answer("1984") == "1,984"
      assert answer("2026 + 1") == "2,027"
    end

    test "a trailing s that means seconds still means seconds" do
      # `s` is the CLDR abbreviation for `second`, so the decade matcher has to
      # accept it as either — without swallowing real unit expressions.
      assert answer("3 s to ms") == "3,000 milliseconds"
    end
  end

  describe "the running total" do
    # Adding up the dates in a sheet is meaningless. Before this was guarded,
    # the first date seeded the accumulator and the total read as a date while
    # every number below it was skipped.
    test "dates do not contribute to the total" do
      sheet = Sheet.new("June 12, 2026 + 3 weeks\n19\n22", locale: :en)

      assert Sheet.total(sheet) == 41
    end

    test "a sheet of only dates has no total" do
      sheet = Sheet.new("June 12, 2026 + 3 weeks", locale: :en)

      assert Sheet.total(sheet) == nil
    end
  end

  describe "declining rather than guessing" do
    # A week is the one period still declined, and for a reason of its own:
    # the week a reader means begins on the day their locale begins it, Sunday
    # in `en` and Monday in `de`, where a week-precision `Tempo` is the ISO
    # week its calendar defines. Those are different seven days, so the answer
    # would be a confident wrong one.
    test "a week is the locale's, not the calendar's" do
      assert {:error, {:unsupported_temporal, :week}} =
               Temporal.resolve(%{year: 2026, week: 42})
    end

    test "a fractional duration has no unambiguous calendar meaning" do
      {:ok, half_week} = Localize.Unit.new(3.5, "week")

      assert {:error, {:fractional_duration, 3.5}} = Temporal.duration(half_week)
    end

    test "an empty field map resolves to nothing" do
      assert Temporal.resolve(%{}) == {:error, :no_temporal_fields}
    end
  end

  test "French reads a month with `de` elided onto it as it reads one without" do
    for {elided, plain} <- [
          {"dernier jour d'août 2027", "31 août 2027"},
          {"premier jour d’avril 2027", "1 avril 2027"}
        ] do
      [elided_line, plain_line] = Sheet.new(elided <> "\n" <> plain, locale: :fr).lines

      assert is_binary(plain_line.formatted)
      assert elided_line.formatted == plain_line.formatted
    end
  end
end
