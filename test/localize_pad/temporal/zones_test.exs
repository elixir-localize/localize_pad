defmodule LocalizePad.Temporal.ZonesTest do
  use ExUnit.Case, async: true

  alias LocalizePad.{Sheet, Tokenizer}
  alias LocalizePad.Temporal.Zones

  @december ~U[2026-12-26 09:00:00Z]
  @july ~U[2026-07-15 09:00:00Z]

  defp zone(name, locale) do
    case Zones.resolve(name, locale) do
      {:ok, zone} -> zone.name
      :error -> :error
    end
  end

  defp answer(source, locale, moment) do
    sheet = Sheet.new(source, locale: locale, reference_datetime: moment)
    List.last(sheet.lines).formatted
  end

  describe "an abbreviation" do
    test "names one place, summer or winter" do
      assert zone("PST", :en) == "America/Los_Angeles"
      assert zone("PDT", :en) == "America/Los_Angeles"
      assert zone("Pacific Daylight Time", :en) == "America/Los_Angeles"
    end

    # To every locale but US English `EST` is an old identifier, which is
    # Panama and keeps no summer time.
    test "in American English is read in every locale" do
      for locale <- [:en, :"en-GB", :"en-AU", :de, :fr, :es, :ja] do
        assert zone("EST", locale) == "America/New_York", inspect(locale)
        assert zone("MST", locale) == "America/Denver", inspect(locale)
        assert zone("PDT", locale) == "America/Los_Angeles", inspect(locale)
      end
    end

    test "is read in the locale's own words" do
      assert zone("MEZ", :de) == "Europe/Berlin"
      assert zone("MESZ", :de) == "Europe/Berlin"
      assert zone("BST", :"en-GB") == "Europe/London"
      assert zone("AEDT", :"en-AU") == "Australia/Sydney"
      assert zone("JST", :ja) == "Asia/Tokyo"
      assert zone("MEZ", :fr) == :error
    end

    # The LiveView sets its process's locale, and the sheet has one of its own.
    test "does not depend on the locale of the process" do
      Localize.put_locale(:de)

      assert zone("PST", :en) == "America/Los_Angeles"
      assert zone("MEZ", :en) == :error
    end

    test "is not any word in capitals" do
      for word <- ["USD", "VAT", "NATO", "km/h", "and/or", "Lunch Time"] do
        assert zone(word, :en) == :error, word
      end
    end

    # British English also has `GST` for Gulf Standard Time.
    test "gives way to a tax" do
      assert answer("GST = 10%\n$300 + GST", :"en-GB", @december) == "US$330.00"
      assert answer("GST = 10%\n$300 + GST", :"en-AU", @december) =~ "330.00"
    end
  end

  describe "a fixed offset" do
    test "is a zone, however it is written" do
      for name <- ["GMT+2", "UTC+2", "gmt+2", "GMT +2", "GMT+02:00", "GMT+0200", "+02:00"] do
        assert zone(name, :en) == "+02:00", name
      end

      assert zone("UTC−4", :en) == "-04:00"
      assert zone("UTC+5:30", :de) == "+05:30"
      assert zone("utc", :en) == "Etc/UTC"
    end

    test "is one token where it stands" do
      source = "6pm Chicago in UTC+5:30 please"
      {:ok, tokens} = Tokenizer.tokenize(source, locale: :en)

      assert [token] = Enum.filter(tokens, &(&1.kind == :zone))
      assert binary_part(source, token.start, token.length) == "UTC+5:30"
      assert List.last(tokens).source == "please"
    end

    test "is not a sum" do
      {:ok, tokens} = Tokenizer.tokenize("6pm UTC + 2 hours", locale: :en)

      assert Enum.map(tokens, & &1.kind) == [:temporal, :operator, :number, :unit]
    end
  end

  describe "a time asked for in an abbreviation" do
    # Out of season it was a bare offset, `-07:00`, which no clock is kept in.
    test "is answered at any time of year" do
      assert answer("6pm Sydney in PDT", :en, @december) == "11:00\u202FPM"
      assert answer("6pm Sydney in PST", :en, @july) == "1:00\u202FAM"
    end

    test "is the same as in the place it stands for" do
      for moment <- [@december, @july] do
        new_york = answer("18 Uhr Sydney in New York", :de, moment)

        assert is_binary(new_york)
        assert answer("18 Uhr Sydney in EST", :de, moment) == new_york
      end
    end

    test "is read beside the time as it is after it" do
      assert answer("18 Uhr EST in Tokio", :de, @july) == "07:00"
      assert answer("18 Uhr EST in Tokio", :de, @december) == "08:00"
      assert answer("18 Uhr PST in Tokio", :de, @july) == "10:00"
      assert answer("18 Uhr MEZ in Tokio", :de, @july) == "01:00"
    end
  end

  # The rules are this application's and the names are Almanac's, so either can
  # be left behind when IANA adds a zone.
  test "every zone Almanac names is one the time zone database knows" do
    named = Almanac.Zones.zones() ++ Almanac.Cities.zones()

    assert Enum.reject(named, &match?({:ok, _now}, DateTime.now(&1))) == []
  end
end
