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

  test "numbers are not times" do
    for source <- ["9-17", "2020-2025", "10:30-1", "2026-06-15", "3:2-1:4", "", "–"] do
      assert TimeRange.dashes(source, :en) == [], source
    end
  end
end
