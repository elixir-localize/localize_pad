defmodule LocalizePad.Tokenizer.TimeOfDayTest do
  use ExUnit.Case, async: true

  alias LocalizePad.{Sheet, Tokenizer}

  @saturday ~U[2026-12-26 09:00:00Z]

  defp answer(source, locale) do
    [line] = Sheet.new(source, locale: locale, reference_datetime: @saturday).lines

    # CLDR puts a no-break space between some numbers and their units.
    String.replace(line.formatted, "\u00A0", " ")
  end

  defp kinds(source, locale) do
    {:ok, tokens} = Tokenizer.tokenize(source, locale: locale)
    Enum.map(tokens, & &1.kind)
  end

  describe "German's um" do
    test "says when, before a time" do
      for source <- ["um 18 Uhr", "Um 18 Uhr", "um 18:00", "um 18:00 Uhr", "Treffen um 18 Uhr"] do
        assert answer(source, :de) == "18:00", source
      end

      assert answer("um 18 Uhr + 2 Stunden", :de) == "20:00"
      assert answer("um 18 Uhr bis 20 Uhr", :de) == "2 Stunden"
    end

    test "says by how much, before a quantity" do
      assert answer("Preis um 20 % senken", :de) == "20 %"
      assert answer("um 2 km", :de) == "2 Kilometer"
    end

    test "is still a micrometre where one is measured or asked for" do
      assert answer("5 um", :de) == "5 Mikrometer"
      assert answer("5 um in mm", :de) == "0,005 Millimeter"
      assert answer("10 mm in um", :de) == "10.000 Mikrometer"
      assert answer("5 um + 3 um", :de) == "8 Mikrometer"
      assert answer("5 um in mm", :en) == "0.005 millimeters"
    end

    test "is not one after a number, when a time follows" do
      refute :unit in kinds("Tisch für 5 um 18 Uhr", :de)
    end
  end

  describe "a day and the time on it" do
    test "are one, in each language's own words" do
      for {source, locale, expected} <- [
            {"tomorrow at 6 PM", :en, "Dec 27, 2026, 6:00\u202FPM"},
            {"tomorrow 6 PM", :en, "Dec 27, 2026, 6:00\u202FPM"},
            {"last day of the month at 6 PM", :en, "Dec 31, 2026, 6:00\u202FPM"},
            {"morgen um 18 Uhr", :de, "27.12.2026, 18:00"},
            {"15. Juni 2026 um 18 Uhr", :de, "15.06.2026, 18:00"},
            {"letzter Tag des Monats um 18 Uhr", :de, "31.12.2026, 18:00"},
            {"demain à 18:00", :fr, "27 déc. 2026, 18:00"},
            {"mañana a las 18:00", :es, "27 dic 2026, 18:00"},
            {"15 de junio de 2026 a las 18:00", :es, "15 jun 2026, 18:00"},
            {"明日の18時", :ja, "2026/12/27 18:00"},
            {"明日18時に", :ja, "2026/12/27 18:00"}
          ] do
        assert answer(source, locale) == expected, source
      end
    end

    test "can be counted on from" do
      assert answer("tomorrow at 6 PM + 8 hours", :en) == "Dec 28, 2026, 2:00\u202FAM"
    end

    test "are left apart when there is no day, or no time" do
      for source <- ["now at 6 PM", "this month at 6 PM", "tomorrow at 5 kg", "tomorrow at"] do
        {:ok, [first | _rest]} = Tokenizer.tokenize(source, locale: :en)

        refute match?({:at, _day, _time}, first.value), source
      end
    end

    test "keep their place in the line" do
      source = "Treffen morgen um 18 Uhr"
      {:ok, tokens} = Tokenizer.tokenize(source, locale: :de)

      assert for(token <- tokens, do: binary_part(source, token.start, token.length)) ==
               ["Treffen", "morgen um 18 Uhr"]
    end
  end
end
