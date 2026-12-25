defmodule LocalizePad.Temporal.TimeRangeTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Sheet
  alias LocalizePad.Temporal.TimeRange

  @moment ~U[2026-12-26 09:00:00Z]

  defp answer(source, locale \\ :en) do
    line =
      source
      |> Sheet.new(locale: locale, reference_datetime: @moment)
      |> Map.fetch!(:lines)
      |> List.last()

    if is_binary(line.formatted) do
      String.replace(line.formatted, ["\u202F", "\u00A0"], " ")
    else
      line.error
    end
  end

  describe "a dash between two times" do
    # `-17:00` was read as an offset from UTC, so this answered 9:00.
    test "is a range, however it is spaced" do
      for source <- ["9:00-17:00", "9:00 - 17:00", "9:00 -17:00", "9:00- 17:00"] do
        assert answer(source) == "8 hours", source
      end
    end

    test "is a range, whichever dash it is" do
      for source <- ["9:00–17:00", "9:00 – 17:00", "9:00—17:00", "9:00−17:00", "9:00~17:00"] do
        assert answer(source) == "8 hours", source
      end
    end

    test "is a range where the end could be an offset" do
      assert answer("9:00-10:00") == "1 hour"
      assert answer("22:00-06:00") == "8 hours"
      assert answer("9:30-10:15") == "45 minutes"
    end

    test "is a range between hours that say they are" do
      assert answer("9am-5pm") == "8 hours"
      assert answer("9:00 AM–5:00 PM") == "8 hours"
      assert answer("9 Uhr-17 Uhr", :de) == "8 Stunden"
      assert answer("9:00 a. m.-5:00 p. m.", :es) == "8 horas"
      assert answer("午前9時〜午後5時", :ja) == "8 時間"
    end

    test "is a range after a date in words, on that day" do
      assert answer("tomorrow at 9:00-17:00") == "8 hours"
      assert answer("tomorrow at 9:00 - 17:00") == "8 hours"
      assert answer("June 15, 2026 9:00-17:00") == "8 hours"
    end

    test "is a range in a place" do
      assert answer("9:00-17:00 Sydney") == "8 hours"
      assert answer("9:00-17:00 London and 9:00-17:00 New York") == "3 hours"
      assert answer("9:00 Sydney-17:00 London") == "19 hours"
    end
  end

  describe "a dash that is a sign" do
    test "is an offset after an ISO 8601 date" do
      assert answer("2026-06-15T18:00:00-05:00 in Chicago") == "Jun 15, 2026, 6:00 PM"
      assert answer("2026-06-15 18:00-05:00 in Chicago") == "Jun 15, 2026, 6:00 PM"
    end

    test "is a range there when no offset is so far from UTC" do
      assert answer("2026-06-15 09:00-17:00") == "8 hours"
    end

    test "is an offset with a space before it and none after" do
      assert answer("18:00 -05:00 in Chicago") == "5:00 PM"
    end

    test "is an offset after GMT or UTC" do
      assert answer("9:00 GMT-05:00 in Chicago") == "8:00 AM"
      assert answer("9:00 UTC-5:00 in Chicago") == "8:00 AM"
      assert answer("9:00 UTC-17:00 UTC") == "8 hours"
    end
  end

  describe "a dash between two dates" do
    test "is a span, where it cannot be a minus sign" do
      assert answer("June 15 – June 17") == "2 days"
      assert answer("today – tomorrow") == "1 day"
    end

    test "is still a subtraction where it can" do
      assert answer("June 16 - June 15") == {:interval, :order}
    end
  end

  # A number was read on its own, so `9-5pm` was a subtraction.
  describe "a number at one end" do
    test "is an hour where the other end is a time" do
      for source <- ["9:00-17", "9-17:00", "9:00 – 17", "9 to 17:00", "9:00 to 17"] do
        assert answer(source) == "8 hours", source
      end

      assert answer("9-17 Uhr", :de) == "8 Stunden"
      assert answer("von 9 bis 17 Uhr", :de) == "8 Stunden"
      assert answer("de 9 a 17:00", :es) == "8 horas"
      assert answer("9〜17時", :ja) == "8 時間"
      assert answer("明日9-17時", :ja) == "8 時間"
    end

    test "is an hour on a day and in a place" do
      assert answer("tomorrow 9-5pm") == "8 hours"
      assert answer("9am-5 Sydney") == "8 hours"
      assert answer("9-5pm London and 9-5pm New York") == "3 hours"
    end

    test "runs to midnight" do
      assert answer("18:00-24") == "6 hours"
      assert answer("9-24:00") == "15 hours"
      assert answer("18-24 Uhr", :de) == "6 Stunden"
    end

    test "is a number where nothing says it is an hour" do
      assert answer("9-17") == "-8"
      assert answer("9-17 km") == {:incompatible, :number, "kilometer"}
      assert answer("$9-5pm") != "8 hours"
      assert answer("5 + 9-5pm") != "8 hours"
    end

    test "is an amount where a unit follows it" do
      assert answer("9:00 - 17 minutes") == "8:43 AM"
      assert answer("9:00 - 2 hours") == "7:00 AM"
      assert answer("9am - 2h") == "7:00 AM"
    end

    test "is a day beside a month" do
      for source <- ["June 15-5pm", "9:00-17 June"] do
        assert TimeRange.find(source, :en).between == [], source
      end
    end

    test "is still an offset where it was one" do
      assert answer("18:00 -05 in Chicago") == "5:00 PM"
      assert answer("9:00 GMT-5 in Chicago") == "8:00 AM"
      assert answer("2026-06-15T18:00:00-05 in Chicago") == "Jun 15, 2026, 6:00 PM"
    end
  end

  # `2:30-5pm` was fourteen and a half hours.
  describe "a half of the day given once" do
    test "is where the range is the shorter" do
      assert answer("9-5pm") == "8 hours"
      assert answer("2-5pm") == "3 hours"
      assert answer("11-1pm") == "2 hours"
      assert answer("12-1pm") == "1 hour"
      assert answer("2:30-5pm") == "2 hours, 30 minutes"
      assert answer("9am-5:30") == "8 hours, 30 minutes"
      assert answer("10pm-6") == "8 hours"
      assert answer("9-5 p.m.") == "8 hours"
      assert answer("午前9時-5時", :ja) == "8 時間"
      assert answer("午後2-5時", :ja) == "3 時間"
    end

    test "does not move an hour on a clock of twenty-four" do
      assert answer("02:30-5pm") == "14 hours, 30 minutes"
      assert answer("13-5pm") == "4 hours"
    end
  end

  describe "an hour written with an h" do
    test "is a time of day in a range" do
      assert answer("9h-17h", :fr) == "8 heures"
      assert answer("de 9h à 17h", :fr) == "8 heures"
      assert answer("9-17h", :de) == "8 Stunden"
    end

    test "is a length of time in a sum" do
      assert answer("17h-9h") == "8 hours"
      assert answer("17h - 9h") == "8 hours"
      assert answer("8h - 10h") == "-2 hours"
    end
  end

  test "numbers are not times" do
    for source <- ["9-17", "2020-2025", "2026-06-15", "3:2-1:4", "2-3h", "٩-5pm", "", "–"] do
      assert TimeRange.find(source, :en) == %{between: [], hours: [], turned: %{}}, source
    end
  end
end
