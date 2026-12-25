defmodule LocalizePad.Temporal.MomentTest do
  use ExUnit.Case, async: true

  doctest LocalizePad.Temporal.Moment

  alias LocalizePad.Sheet

  @moment ~U[2026-12-26 09:00:00Z]

  defp line(source, options) do
    options = Keyword.merge([locale: :en, reference_datetime: @moment], options)

    source
    |> Sheet.new(options)
    |> Map.fetch!(:lines)
    |> List.last()
  end

  defp answer(source, options \\ []) do
    line = line(source, options)

    if is_binary(line.formatted) do
      String.replace(line.formatted, "\u202F", " ")
    else
      line.error
    end
  end

  describe "a time at a fixed offset" do
    # The offset was dropped, so none of these could be converted.
    test "is read on another clock" do
      assert answer("6pm GMT+2 in Chicago") == "10:00 AM"
      assert answer("6pm +02:00 in Chicago") == "10:00 AM"
      assert answer("6pm UTC-5 in UTC+5:30") == "4:30 AM"
      assert answer("18:00 UTC+2 in Tokio", locale: :de) == "01:00"
      assert answer("18:00 UTC+2 à Tokyo", locale: :fr) == "01:00"
    end

    test "is what another time is asked for in" do
      assert answer("6pm Chicago in GMT+2") == "2:00 AM"
      assert answer("6pm Chicago in GMT-5") == "7:00 PM"
      assert answer("6pm Chicago in UTC+5:30") == "5:30 AM"
      assert answer("6pm Chicago in +02:00") == "2:00 AM"
      assert answer("18:00 Tokyo en GMT-3", locale: :es) == "6:00"
    end

    test "is still a time to add to and measure from" do
      assert answer("6pm GMT-5 + 2 hours") == "8:00 PM"
      assert answer("6pm GMT+2 - 1 hour") == "5:00 PM"
      assert answer("9am to 5pm GMT+2") == "8 hours"
      assert answer("6pm GMT+2 to 8pm") == "2 hours"
    end
  end

  describe "a time in a place on a given day" do
    test "keeps the day" do
      assert answer("June 15, 2026 at 6 PM Sydney") == "Jun 15, 2026, 6:00 PM"
      assert answer("2026-06-15T18:00:00Z") == "Jun 15, 2026, 6:00 PM"
      assert answer("2026-06-15T18:00:00+02:00") == "Jun 15, 2026, 6:00 PM"
    end

    test "is on another day where the clock says so" do
      assert answer("June 15, 2026 at 6 PM Chicago in Sydney") == "Jun 16, 2026, 9:00 AM"
      assert answer("tomorrow at 6pm Sydney in Chicago") == "Dec 27, 2026, 1:00 AM"
      assert answer("morgen um 18 Uhr Tokio in Chicago", locale: :de) == "27.12.2026, 03:00"
    end

    test "is a date for whatever asks for one" do
      assert answer("2026-06-15T18:00:00+02:00 in Hebrew") == "30 Sivan 5786"
      assert answer("2026-06-15T18:00:00+02:00 + 3 days") == "Jun 18, 2026, 6:00 PM"
      assert answer("workdays from 2026-06-15T18:00:00+02:00 to 2026-06-19") == "5"
    end
  end

  describe "a span between two places" do
    test "is measured between the moments" do
      assert answer("2026-06-15T18:00:00+02:00 to 2026-06-16T09:00:00Z") == "17 hours"
      assert answer("9am Sydney to 5pm London") == "19 hours"
      assert answer("June 15, 2026 at 6 PM Chicago to 8 AM Sydney") == "23 hours"
    end

    test "puts an end with no place in the other's" do
      assert answer("2026-06-15 18:00 +02:00 to 2026-06-16 09:00") == "15 hours"
      assert answer("2026-06-15 18:00 to 2026-06-16 09:00 +02:00") == "15 hours"
      assert answer("tomorrow at 9:00 to 17:00 Chicago") == "8 hours"
    end

    test "counts days when one end has no time" do
      assert answer("2026-06-15T18:00:00+02:00 to June 17") == "2 days"
      assert answer("June 13, 2026 to 2026-06-15T18:00:00+02:00") == "2 days"
    end

    test "does not run backwards" do
      assert answer("2026-06-16T18:00:00Z to 2026-06-15T18:00:00Z") == {:interval, :order}
    end
  end

  # `now` resolves to the reader's clock, which is not the clock in Chicago.
  test "now is the same moment everywhere" do
    assert answer("now in Chicago", zone: "Australia/Sydney") == "3:00 AM"
    assert answer("now Chicago", zone: "Australia/Sydney") == "3:00 AM"
    assert answer("now in GMT+2", zone: "Australia/Sydney") == "11:00 AM"
  end
end
