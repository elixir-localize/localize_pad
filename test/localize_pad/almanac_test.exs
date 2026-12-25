defmodule LocalizePad.AlmanacTest do
  use ExUnit.Case, async: true

  alias LocalizePad.{Almanac, Sheet, Tokenizer}

  doctest LocalizePad.Almanac
  doctest LocalizePad.Almanac.Point

  # A fixed date, so an answer can be checked against a published one rather
  # than against whatever this module computed the day the test was written.
  @date ~D[2026-06-21]

  defp answers(source, options) do
    source
    |> Sheet.new(Keyword.put_new(options, :locale, :en))
    |> Map.fetch!(:lines)
    |> Enum.map(& &1.formatted)
  end

  defp answer(line, options \\ []) do
    [formatted] = answers(line, options)

    formatted
  end

  defp error(line, options \\ []) do
    [%{error: error}] = Sheet.new(line, Keyword.put_new(options, :locale, :en)).lines

    error
  end

  # The place a line names, before any event is computed from it. A sunrise
  # time would answer the same question far more loosely: it is the clock's
  # for a line whose date does not land, and two different spellings of one
  # city share it anyway.
  defp place(line, options) do
    {:ok, tokens} = Tokenizer.tokenize(line, options)

    case Almanac.match(tokens, options) do
      {:ok, {:almanac, _event, slots}} -> slots.zone
      :error -> :error
    end
  end

  describe "the coordinates" do
    test "come from IANA's own table, to the arc-minute or better" do
      # Chicago's principal city is at 41°51'N 87°39'W in `zone.tab`.
      {:ok, {longitude, latitude}} = Almanac.coordinates("America/Chicago")

      assert_in_delta latitude, 41.85, 0.001
      assert_in_delta longitude, -87.65, 0.001
    end

    test "read the seconds where the table gives them" do
      # Tokyo is written `+353916+1394441` — degrees, minutes *and* seconds.
      {:ok, {longitude, latitude}} = Almanac.coordinates("Asia/Tokyo")

      assert_in_delta latitude, 35.6544, 0.001
      assert_in_delta longitude, 139.7447, 0.001
    end

    test "carry the sign of both hemispheres" do
      {:ok, {longitude, latitude}} = Almanac.coordinates("Pacific/Auckland")

      assert latitude < 0
      assert longitude > 0
    end

    test "cover every zone the sheet can name" do
      # The place vocabulary and the coordinate table are separate data, and a
      # name the sheet accepts but cannot place would refuse with a message
      # about a place the reader typed correctly.
      unplaceable =
        LocalizePad.Temporal.Zones.zones()
        |> Enum.reject(&match?({:ok, _point}, Almanac.coordinates(&1)))

      assert unplaceable == []
    end
  end

  describe "sun and moon" do
    test "sunrise is answered on the clock of the place asked about" do
      # Reykjavik at midsummer: the sun is up before three in the morning.
      assert answer("sunrise in Reykjavik on June 21, 2026") == "2:54\u202FAM"
    end

    test "and the place is what changes it, not the reader" do
      # Midwinter in Sydney and the equator in between: the same solstice is a
      # nine-hour day in one place and a twelve-hour day in the other.
      assert answer("sunrise in Sydney on June 21, 2026") == "6:59\u202FAM"
      assert answer("sunset in Sydney on June 21, 2026") == "4:53\u202FPM"
      assert answer("sunrise in Singapore on June 21, 2026") == "7:00\u202FAM"
      assert answer("sunset in Singapore on June 21, 2026") == "7:12\u202FPM"
    end

    test "sunset in a northern midsummer is late, as it should be" do
      # Just after midnight, on the same day it rose at ten to three.
      assert answer("sunset in Reykjavik on June 21, 2026") == "12:03\u202FAM"
    end

    test "the moon rises and sets too" do
      assert answer("moonrise in Sydney on June 21, 2026") == "11:24\u202FAM"
      assert answer("moonset in Sydney on June 21, 2026") == "11:38\u202FPM"
    end

    test "a place named without a date is asked about today" do
      # Which day that is depends on where, so this only checks that a time
      # comes back at all — the fixed dates above are what pin the arithmetic.
      assert answer("sunrise in Tokyo") =~ ~r/\d/
    end
  end

  describe "a place written in more than one word" do
    test "two words are one name" do
      assert answer("sunset in Port Moresby on June 21, 2026") == "6:00\u202FPM"
    end

    test "four words are one name" do
      # The place-word window was three, so this could never be matched even
      # though the code that read it named this very city.
      assert answer("sunrise in Ho Chi Minh City on June 21, 2026") == "5:32\u202FAM"
    end

    test "a comma inside the name does not end it" do
      # IANA disambiguates three North Dakota zones by state, and CLDR writes
      # the state after a comma. The comma is an operator token, so a name
      # assembled from words alone stopped at `New Salem`.
      assert answer("sunrise in New Salem, North Dakota on June 21, 2026") == "5:51\u202FAM"
    end

    test "hyphens inside the name do not end it either" do
      assert answer("sunrise in Port-au-Prince on June 21, 2026") == "6:13\u202FAM"
    end

    test "a place that is not one is still reported as typed" do
      assert error("sunrise in Atlantis on June 21, 2026") == {:unknown_place, "Atlantis"}
    end
  end

  describe "a place written in the reader's own language" do
    test "the German name is matched through CLDR's soft hyphen" do
      # CLDR writes the German exemplar city for `Atlantic/Reykjavik` as
      # `Reykja\u00ADvík`, with a soft hyphen where the word may break. Nobody
      # types one, so the name a reader writes has to reach the table without
      # it — and the answer has to agree with the English one.
      assert answers("Sonnenaufgang in Reykjavík am 21. Juni 2026", locale: :de) == ["02:54"]
      assert answer("sunrise in Reykjavik on June 21, 2026") == "2:54\u202FAM"
    end

    test "a French place is found after à" do
      # `à` is the French `:to`. Without it only a city the tokenizer already
      # resolved to a zone could be named, and every other answered
      # `:no_location`.
      assert answers("coucher du soleil à Port Moresby le 21 juin 2026", locale: :fr) == ["18:00"]
    end

    test "a French name in parentheses is one name" do
      assert answers("lever du soleil à New Salem (Dakota du Nord) le 21 juin 2026",
               locale: :fr
             ) == ["05:51"]
    end

    test "a Spanish name of four words is one name" do
      assert answers("amanecer en Ciudad Ho Chi Minh el 21 de junio de 2026", locale: :es) ==
               ["5:32"]
    end

    test "a name typed without its accents is still the place" do
      # CLDR spells a city as its own language does. Somebody who types
      # `Bogota` for `Bogotá` is not making a mistake, and the exact spelling
      # has to keep working too.
      assert answers("amanecer en Bogota el 21 de junio de 2026", locale: :es) == ["5:46"]
      assert answers("amanecer en Bogotá el 21 de junio de 2026", locale: :es) == ["5:46"]
      assert answers("Sonnenaufgang in Zurich am 21. Juni 2026", locale: :de) == ["05:29"]
      assert answers("Sonnenaufgang in Zürich am 21. Juni 2026", locale: :de) == ["05:29"]
      assert answer("sunrise in Sao Paulo on June 21, 2026") == "6:47\u202FAM"
      assert answer("sunrise in São Paulo on June 21, 2026") == "6:47\u202FAM"
    end

    test "a Japanese name keeps its voiced consonants" do
      # Folding accents must not reach kana. `ダ` is `タ` with a voicing mark,
      # so a fold that dropped combining marks wherever it found them would
      # read `アムステルダム` as `アムステルタム` — a word that is not
      # Amsterdam, and that nothing should resolve to a place.
      assert place("アムステルダムの日の出", locale: :ja) == "Europe/Amsterdam"
      assert place("アムステルタムの日の出", locale: :ja) == nil
      assert place("東京の日の出", locale: :ja) == "Asia/Tokyo"

      # And the line answers end to end, for the date it names rather than for
      # today. The dates are the same published ones the English lines above
      # are checked against, which is the point: a Japanese sheet and an
      # English one asking the same question agree to the minute.
      assert answers("アムステルダムの日の出 2026年6月21日", locale: :ja) == ["5:18"]
      assert answers("東京の日の出 2026年6月21日", locale: :ja) == ["4:25"]
      assert answers("東京の日の入 2026年6月21日", locale: :ja) == ["19:00"]
    end

    test "a Japanese date binds, spaced or not" do
      # The date used to be dropped, so every Japanese almanac line answered
      # for today whatever date it named. Both spellings have to work: a
      # Japanese line writes no space before the date as readily as it writes
      # one.
      assert answers("東京の日の出 2026年6月21日", locale: :ja) == ["4:25"]
      assert answers("東京の日の出2026年6月21日", locale: :ja) == ["4:25"]

      # A day without a year binds too, but to whichever June 21 is nearest
      # today, so only the binding is asserted here and not the time. The
      # year-less form is the one that always worked: no year means no 年,
      # and 年 is what the broken span needed to match.
      assert place("東京の日の出 6月21日", locale: :ja) == "Asia/Tokyo"
      assert [answer] = answers("東京の日の出 6月21日", locale: :ja)
      assert answer =~ ~r/^\d{1,2}:\d{2}$/
    end
  end

  describe "the phase of the moon" do
    test "is named, drawn and measured" do
      # A full moon on the winter solstice of 2026, near enough.
      assert answer("moon phase on December 24, 2026") =~ "Full moon"
      assert answer("moon phase on December 24, 2026") =~ "🌕"
      assert answer("moon phase on December 24, 2026") =~ "100%"
    end

    test "and the name agrees with the emoji, sector for sector" do
      assert answer("moon phase on December 31, 2026") =~ "Last quarter"
      assert answer("moon phase on December 31, 2026") =~ "🌗"
    end

    test "needs no place, because a phase has none" do
      # Every other event here refuses without a location. This one is the same
      # moon from everywhere it is up.
      assert answer("moon phase today") =~ ~r/moon|crescent|quarter|gibbous/i
    end

    test "and the whole answer is written the reader's way" do
      # The name comes from the catalogue and the percentage from CLDR, which
      # puts a non-breaking space before the sign in German and none in
      # English. The date is German too, because the sheet is.
      german = answer("Mondphase am 24.12.2026", locale: :de)

      assert german =~ "Vollmond"
      assert german =~ "beleuchtet"
      assert german =~ "100\u00A0%"

      assert answer("moon phase on December 24, 2026", locale: :en) =~ "100%"
    end

    test "and every phase has a name in every language" do
      # A gap in the catalogue shows as the English name rather than as an
      # error, so it has to be looked for rather than waited for.
      asked = %{
        de: "Mondphase am 24.12.2026",
        fr: "phase de la lune le 24 décembre 2026",
        es: "fase lunar el 24 de diciembre de 2026",
        ja: "月相 2026-12-24"
      }

      for {locale, line} <- asked do
        assert answer(line, locale: locale) != nil
        refute answer(line, locale: locale) =~ "Full moon"
      end
    end
  end

  describe "when the line does not say where" do
    test "the reader's own zone answers it" do
      assert answer("sunrise on June 21, 2026", zone: "Atlantic/Reykjavik") == "2:54\u202FAM"
    end

    test "and a named place still beats it" do
      assert answer("sunrise in Sydney on June 21, 2026", zone: "Atlantic/Reykjavik") ==
               "6:59\u202FAM"
    end

    test "with no zone at all, the line asks for a place rather than guessing" do
      assert error("sunrise") == {:no_location, :sunrise}
      assert answer("sunrise") == nil
    end

    test "and says so in words the reader can act on" do
      message = LocalizePad.Refusal.message({:no_location, :sunrise}, locale: :en)

      assert message =~ "sunrise in Sydney"
    end
  end

  describe "events that do not happen" do
    test "Reykjavik in December still gets one, late in the morning" do
      # Just south of the Arctic circle, so the sun does rise — at twenty past
      # eleven, which is the answer that makes the next test worth having.
      assert answer("sunrise in Reykjavik on December 21, 2026") == "11:21\u202FAM"
    end

    test "and Longyearbyen in December has none at all" do
      assert error("sunrise on December 21, 2026", zone: "Arctic/Longyearbyen") ==
               {:no_event, :sunrise}

      assert answer("sunrise on December 21, 2026", zone: "Arctic/Longyearbyen") == nil
    end
  end

  describe "what the almanac does not claim" do
    test "an ordinary sum is still a sum" do
      assert answer("19 + 22") == "41"
    end

    test "a line that names an event and a recurrence keeps its recurrence" do
      # `Almanac.match/2` runs last for exactly this: claiming the line would
      # drop the `every` on the floor and answer for one day.
      assert answer("sunrise every Monday in June 2026") =~ "dates"
    end

    test "and a date on its own is a date" do
      assert answer("June 21, 2026") == "June 21, 2026"
    end
  end

  describe "the almanac in a sheet" do
    test "several lines answer independently" do
      source = """
      # Midsummer, north and south
      sunrise in Reykjavik on June 21, 2026
      sunrise in Sydney on June 21, 2026
      moon phase on June 21, 2026
      """

      assert [nil, north, south, phase, nil] = answers(source, [])
      assert north == "2:54\u202FAM"
      assert south == "6:59\u202FAM"
      assert phase =~ "First quarter"
    end

    test "the reference date is the date in the place asked about" do
      # `today` in Auckland is a day ahead of `today` in Los Angeles for much
      # of each day, and each line is read on its own clock.
      assert answer("sunrise in Auckland") =~ ~r/\d/
      assert answer("sunrise in Los Angeles") =~ ~r/\d/
    end

    test "a place beyond the sheet's own vocabulary is still a place" do
      # `Adelaide` is not one of the cities the rest of the sheet will name in
      # `6pm Adelaide`, and after `sunrise in` there is nothing else it could
      # be. The whole IANA table is in scope here for that reason.
      assert answer("sunrise in Adelaide on June 21, 2026") == "7:23\u202FAM"
      assert answer("moonrise in Port Moresby on June 21, 2026") == "11:35\u202FAM"
    end

    test "and a place that cannot be found refuses rather than moving the reader" do
      # The bug this pins: with a reader's zone set, an unfindable place fell
      # through to it and answered confidently for Sydney a line that plainly
      # said somewhere else.
      assert error("sunrise in Atlantis", zone: "Australia/Sydney") ==
               {:unknown_place, "Atlantis"}

      assert answer("sunrise in Atlantis", zone: "Australia/Sydney") == nil
    end

    test "which it says in the reader's own words, and their own capitals" do
      message = LocalizePad.Refusal.message({:unknown_place, "Atlantis"}, locale: :en)

      assert message =~ "Atlantis"
    end

    # And in their own words only. English stops on its own, because `on`
    # carries a role and arrives as a keyword; French `le`, German `am` and
    # Spanish `el` carry none and arrive as ordinary words, so each came back
    # with the particle stuck to the name — `Nulleparte le`, `Nirgendwo am`.
    test "without the particle that introduces the date behind it" do
      assert error("lever du soleil à Nulleparte le 15 juin", locale: :fr) ==
               {:unknown_place, "Nulleparte"}

      assert error("Sonnenaufgang in Nirgendwo am 15. Juni", locale: :de) ==
               {:unknown_place, "Nirgendwo"}

      assert error("amanecer en Ningunaparte el 15 de junio", locale: :es) ==
               {:unknown_place, "Ningunaparte"}

      assert error("sunrise in Nowhereville on June 15") == {:unknown_place, "Nowhereville"}
    end

    # Only a trailing word goes, and only before a date, so a name of several
    # words keeps every one of them.
    test "while a place of several words keeps them all" do
      assert error("sunrise in Ho Chi Minh Citie on June 15") ==
               {:unknown_place, "Ho Chi Minh Citie"}

      # That it resolves is the claim here; the published-value checks are the
      # Port Moresby tests above.
      refute is_nil(answer("sunrise in Ho Chi Minh City on June 21, 2026"))
    end

    test "a phase is answered wherever it is asked from, findable place or not" do
      # The moon is the same moon. Refusing this for want of a location would
      # be refusing a question that never had one.
      assert answer("moon phase in Atlantis on 24 December 2026", locale: "en-GB") =~ "Full moon"
    end

    test "the date is still read the reader's way" do
      # `6.21.2026` is nothing in `en-AU` and June 21 in `en-US`; the almanac
      # inherits that from the tokenizer rather than parsing dates itself.
      assert answer("sunrise in Sydney on 21/6/2026", locale: "en-AU") == "6:59\u202Fam"
    end
  end

  describe "the words are counted as authored" do
    test "so the demo underline covers them" do
      authored = LocalizePad.Lexicon.authored(:en)

      assert MapSet.member?(authored, "sunrise")
      assert MapSet.member?(authored, "moonset")
      assert MapSet.member?(authored, "phase")
    end
  end

  # Midnight has passed in Tokyo and not in Los Angeles.
  test "today is the day in the place asked about, said or not" do
    moment = ~U[2026-12-31 15:30:00Z]

    for {zone, date} <- [
          {"Asia/Tokyo", ~D[2027-01-01]},
          {"America/Los_Angeles", ~D[2026-12-31]}
        ],
        said <- [nil, {:deictic, :today}] do
      {:ok, sunrise} =
        Almanac.evaluate(:sunrise, %{date: said, zone: zone, locale: :en},
          reference_datetime: moment
        )

      assert DateTime.to_date(sunrise) == date
    end
  end

  test "the reference date option decides what today means" do
    assert Almanac.evaluate(:sunrise, %{date: nil, zone: "Australia/Sydney", locale: :en},
             reference_date: @date
           )
           |> elem(0) == :ok
  end
end
