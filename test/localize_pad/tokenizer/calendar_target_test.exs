defmodule LocalizePad.Tokenizer.CalendarTargetTest do
  use ExUnit.Case, async: true

  alias LocalizePad.{Highlight, Sheet, Tokenizer}

  defp answer(source, locale) do
    source
    |> Sheet.new(locale: locale)
    |> Map.fetch!(:lines)
    |> List.last()
    |> Map.fetch!(:formatted)
  end

  defp kinds(source, locale) do
    {:ok, tokens} = Tokenizer.tokenize(source, locale: locale)
    Enum.map(tokens, & &1.kind)
  end

  describe "a date asked for in another calendar" do
    test "is converted in each language's own words" do
      for {date, locale, expected, phrases} <- [
            {"June 21, 2026", :en, "6 Tamuz 5786",
             ["in Hebrew", "in the Hebrew calendar", "in Jewish", "on the Hebrew calendar"]},
            {"21. Juni 2026", :de, "6. Tammus 5786 AM",
             ["in hebräisch", "im jüdischen Kalender", "nach dem hebräischen Kalender"]},
            {"21 juin 2026", :fr, "6 tamouz 5786 A. M.",
             ["en hébreu", "dans le calendrier hébraïque", "au calendrier juif"]},
            {"21 de junio de 2026", :es, "6 de tamuz de 5786 AM",
             ["en hebreo", "en el calendario judío", "al calendario hebreo"]},
            {"2026年6月21日", :ja, "AM5786年10月6日", ["をユダヤ暦で", " → ヘブライ暦"]}
          ],
          phrase <- phrases do
        assert answer("#{date} #{phrase}", locale) == expected, phrase
      end
    end

    test "including the ones that answered the date unchanged" do
      assert answer("June 21, 2026 in Islamic", :en) == "Muharram 6, 1448 AH"
      assert answer("June 21, 2026 in Dangi", :en) =~ "Fifth Month 7"
      assert answer("June 21, 2026 in Vietnamese", :en) =~ "Fifth Month 7"
      assert answer("2026年6月21日を和暦で", :ja) == "令和8年6月21日"
    end

    test "after an arrow, whatever the language" do
      assert answer("June 21, 2026 → Hebrew", :en) == "6 Tamuz 5786"
      assert answer("21. Juni 2026 → hebräisch", :de) == "6. Tammus 5786 AM"
      assert answer("June 21, 2026 -> Hebrew", :en) == "6 Tamuz 5786"
    end

    test "with no word between, when the name can only be a calendar" do
      assert answer("June 21, 2026 Hebrew calendar", :en) == "6 Tamuz 5786"
      assert answer("2026年6月21日 和暦", :ja) == "令和8年6月21日"
      assert answer("June 21, 2026 Hebrew", :en) == nil
    end

    test "whether it is written, worked out or named" do
      assert answer("June 21, 2026 + 3 weeks in Hebrew", :en) == "27 Tamuz 5786"
      assert answer("launch = June 21, 2026\nlaunch in Hebrew", :en) == "6 Tamuz 5786"
      assert answer("launch = June 21, 2026\nlaunch + 3 weeks in Hebrew", :en) == "27 Tamuz 5786"
    end
  end

  describe "a name that is only a word" do
    test "is left alone where no date can be asked for" do
      assert answer("5 Chinese lamps", :en) == "5"
      assert answer("5 Chinese lamps + 2", :en) == "7"
      assert answer("200 EUR in Persian rugs", :en) == "€200.00"

      for {source, locale} <- [
            {"20 EUR en chino", :es},
            {"20 EUR au chinois", :fr},
            {"3 weeks in Japanese", :en}
          ] do
        refute :calendar in kinds(source, locale), source
      end
    end

    test "is left alone after a date, when no calendar is asked for" do
      assert answer("June 21, 2026 for the Chinese restaurant", :en) == "June 21, 2026"
      assert answer("21. Juni 2026 im japanischen Restaurant", :de) == "21. Juni 2026"
    end

    test "is part of a currency's name before it is a calendar" do
      assert :currency in kinds("200 EUR in Chinese yuan", :en)
      refute :calendar in kinds("June 21, 2026: 200 EUR in Chinese yuan", :en)
    end
  end

  test "the words it takes keep their place in the line" do
    source = "21. Juni 2026 im jüdischen Kalender"
    {:ok, tokens} = Tokenizer.tokenize(source, locale: :de)

    placed = for token <- tokens, do: binary_part(source, token.start, token.length)

    assert placed == ["21. Juni 2026", "im", "jüdischen Kalender"]
  end

  test "a conversion nobody wrote does not disturb the highlighting" do
    source = "June 21, 2026 Hebrew calendar"

    written =
      source
      |> Highlight.line(locale: :en)
      |> Enum.map_join(fn {_class, text} -> text end)

    assert written == source
  end

  test "text that names nothing is not disturbed" do
    for source <- ["", "in", "in the", "June 21, 2026 in", <<255, 254>>, "in in in the the"] do
      refute :calendar in kinds(source, :en)
    end
  end
end
