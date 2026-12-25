defmodule LocalizePad.Tokenizer.PunctuationTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Sheet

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

  # The bracket was part of the word, so `(5pm)` was five and `(2026-06-15)`
  # was two thousand and five.
  describe "a time or date in brackets" do
    test "is read" do
      assert answer("(5pm)") == "5:00 PM"
      assert answer("meeting (17:00)") == "5:00 PM"
      assert answer("(17 Uhr)", :de) == "17:00"
      assert answer("(5 p. m.)", :es) == "17:00"
      assert answer("（9:00〜17:00）", :ja) == "8 時間"
      assert answer("(2026-06-15)") == "June 15, 2026"
      assert answer("(June 15, 2026)") == "June 15, 2026"
      assert answer("(15 juin 2026)", :fr) == "15 juin 2026"
    end

    test "is part of a sum" do
      assert answer("(5pm) + 1 hour") == "6:00 PM"
      assert answer("(5pm + 2 hours)") == "7:00 PM"
      assert answer("(2026-06-15) + 3 days") == "June 18, 2026"
      assert answer("(5pm Sydney) in Chicago") == "12:00 AM"
    end

    test "leaves sums of numbers alone" do
      assert answer("(5 + 3) * 2") == "16"
      assert answer("(5 km)") == "5 kilometers"
    end
  end

  describe "a range in brackets" do
    test "is the time it lasts" do
      assert answer("(9:00-17:00)") == "8 hours"
      assert answer("(9-5pm)") == "8 hours"
      assert answer("(9am-5pm) - 1 hour") == "7 hours"
      assert answer("(9am-5pm) * 5") == "40 hours"
      assert answer("(9am-5pm) / 2") == "4 hours"
      assert answer("50% of (9am-5pm)") == "4 hours"
      assert answer("(9am-12pm) + (1pm-5:30pm)") == "7.5 hours"
      assert answer("5 hours - (9am-12pm)") == "2 hours"
    end
  end

  describe "a place beside a time" do
    test "is where the time is, in brackets or after a comma" do
      assert answer("6pm (Sydney) in Chicago") == "1:00 AM"
      assert answer("6pm, Sydney in Chicago") == "1:00 AM"
      assert answer("6pm (GMT+2) in Chicago") == "10:00 AM"
    end
  end

  describe "a comma between two ranges" do
    test "adds how long they last" do
      assert answer("9:00-17:00, 18:00-20:00") == "10 hours"
      assert answer("9:00-17:00,18:00-20:00") == "10 hours"
      assert answer("9:00-17:00; 18:00-20:00") == "10 hours"
      assert answer("9-12am, 1-5pm") == "7 hours"
      assert answer("9:00 to 12:15, 13:00 to 17:00") == "7.25 hours"
      assert answer("9 - 12:00, 13:00 - 17:00, 18:00 - 19:00") == "8 hours"
      assert answer("9-12 Uhr, 13-17 Uhr", :de) == "7 Stunden"
      assert answer("9:00〜12:00、13:00〜17:00", :ja) == "7 時間"
    end

    test "is only for ranges" do
      for source <- ["5pm, 6pm", "$5, $6", "1, 2, 3", "9am-5pm, 1 hour lunch"] do
        assert answer(source) == {:unexpected, ","}, source
      end
    end
  end

  describe "a comma between a day and a time" do
    test "joins them" do
      assert answer("tomorrow, 5pm") == "Dec 27, 2026, 5:00 PM"
      assert answer("June 15, 9-5pm") == "8 hours"
    end
  end

  describe "the punctuation of a sentence" do
    test "is not part of the time" do
      for source <- ["5pm.", "5pm,", "5pm!", "5pm?", "“5pm”", "[5pm]", "at 5pm, call Bob"] do
        assert answer(source) == "5:00 PM", source
      end

      assert answer("See you June 15, 2026.") == "June 15, 2026"
    end

    test "is told from the full stop of an abbreviation" do
      for source <- ["5 p.m.", "(5 p.m.)", "at 5 p.m., call Bob"] do
        assert answer(source) == "5:00 PM", source
      end
    end

    test "on its own has no answer" do
      for source <- ["(", ")", "()", "\"", ".", "[", "5pm (", "(5pm"] do
        refute is_binary(answer(source)), source
      end
    end
  end
end
