defmodule LocalizePad.Almanac.UnitsTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Units

  doctest LocalizePad.Almanac.Units

  describe "a unit name shorter than three characters" do
    # The index drops a name of one or two letters, because in an alphabetic
    # script that is an abbreviation rather than a word and collides with
    # ordinary prose more often than it helps.
    test "is still dropped where it is written in letters" do
      assert Units.resolve("em", :de) == :error
      assert Units.resolve("°R", :fr) == :error
    end

    # The same rule read against Japanese dropped 44 of its 230 names, its
    # whole vocabulary of time among them, because every Japanese unit of time
    # is written in one or two characters. A length is a Latin measure of how
    # much a name says.
    test "is a whole word where one character is one" do
      assert Units.resolve("日", :ja) == {:ok, "day"}
      assert Units.resolve("年", :ja) == {:ok, "year"}
      assert Units.resolve("分", :ja) == {:ok, "minute"}
      assert Units.resolve("秒", :ja) == {:ok, "second"}
      assert Units.resolve("時間", :ja) == {:ok, "hour"}
      assert Units.resolve("週間", :ja) == {:ok, "week"}
      assert Units.resolve("か月", :ja) == {:ok, "month"}
    end

    # Not only time. A sheet could not weigh a tonne or measure a temperature
    # either, and those names were dropped by the same rule.
    test "which was never only about time" do
      assert Units.resolve("トン", :ja) == {:ok, "tonne"}
      assert Units.resolve("度", :ja) == {:ok, "degree"}
      assert Units.resolve("馬力", :ja) == {:ok, "horsepower"}
      assert Units.resolve("光年", :ja) == {:ok, "light-year"}
      assert Units.resolve("海里", :ja) == {:ok, "nautical-mile"}
    end

    # Where two units share a name the simpler identifier wins, which is what
    # a reader writing it means. `分` is both a minute and an arc-minute.
    test "and resolves to the simpler of two units that share it" do
      assert Units.resolve("分", :ja) == {:ok, "minute"}
      assert Units.resolve("秒", :ja) == {:ok, "second"}
      assert Units.resolve("日", :ja) == {:ok, "day"}
    end
  end

  describe "a German noun after a preposition" do
    # The dative plural takes `-n` and the genitive singular `-s` or `-es`.
    # CLDR holds the nominative forms and has no reason to hold either, so the
    # case a preposition governs was not a unit at all: `in 3 Metern` was not
    # a length and `letzter Tag des Monats` named no period.
    test "is read in the dative plural" do
      assert Units.resolve("Metern", :de) == {:ok, "meter"}
      assert Units.resolve("Jahren", :de) == {:ok, "year"}
      assert Units.resolve("Monaten", :de) == {:ok, "month"}
    end

    test "and in the genitive singular, in both of its endings" do
      assert Units.resolve("Monats", :de) == {:ok, "month"}
      assert Units.resolve("Monates", :de) == {:ok, "month"}
      assert Units.resolve("Jahres", :de) == {:ok, "year"}
      assert Units.resolve("Jahrs", :de) == {:ok, "year"}
      assert Units.resolve("Quartals", :de) == {:ok, "quarter"}
      assert Units.resolve("Tages", :de) == {:ok, "day"}
    end

    # `-es` goes on a stem ending in a consonant, which is the rule German
    # follows. Without that test the plural `Monate` would also have produced
    # `Monatees`, and the table would have carried a second ending for every
    # vowel-final name in it.
    #
    # Over-generation that remains is deliberate and is the same trade the
    # dative above makes: the genitive is a singular ending and nothing here
    # knows which form is the plural, so `Wochenes` is in the table too. It
    # displaces nothing and nobody types it.
    test "and invents no ending the language does not write" do
      assert Units.resolve("Monatees", :de) == :error
      assert Units.resolve("Jahrees", :de) == :error
      assert Units.resolve("Wochees", :de) == :error
    end

    # Nothing here shortens a name, and the table is built with
    # `Map.put_new/3`, so an invented form can only ever add a reading of a
    # unit CLDR already named — never displace one.
    test "and displaces no name CLDR wrote" do
      for {name, unit} <- [
            {"Meter", "meter"},
            {"Monat", "month"},
            {"Monate", "month"},
            {"Jahr", "year"},
            {"Tag", "day"},
            {"Woche", "week"}
          ] do
        assert Units.resolve(name, :de) == {:ok, unit}
      end
    end
  end

  describe "the Japanese month counter" do
    # CLDR records `か月` and a reader types `ヶ月`, with `ヵ月`, `カ月` and `ケ月`
    # all in use and `箇月` the character the small kana stand in for. The
    # glyph differs, the word does not.
    test "is the same word however it is spelled" do
      for counter <- ~w(か ヶ ヵ カ ケ 箇) do
        assert Units.resolve(counter <> "月", :ja) == {:ok, "month"}
      end
    end

    # Bounded to the one name that needs it: `か月` is the only Japanese unit
    # name containing `か` at all, so no invented spelling can reach another
    # unit, and none can displace a name CLDR wrote.
    test "and invents no spelling of anything else" do
      assert Units.resolve("ヶ", :ja) == :error
      assert Units.resolve("月", :ja) == :error
    end
  end

  describe "a locale written in letters" do
    # The index is unchanged for every one of them, which is the point: this
    # measures the script rather than guessing at a language.
    test "keeps the vocabulary it already had" do
      assert Units.resolve("Wochen", :de) == {:ok, "week"}
      assert Units.resolve("Woche", :de) == {:ok, "week"}
      assert Units.resolve("Tagen", :de) == {:ok, "day"}
      assert Units.resolve("semaine", :fr) == {:ok, "week"}
      assert Units.resolve("meses", :es) == {:ok, "month"}
    end

    test "and still refuses what was never a unit" do
      assert Units.resolve("Frühstück", :de) == :error
      assert Units.resolve("petit-déjeuner", :fr) == :error
    end
  end

  describe "a name typed without its accents" do
    test "is the unit it was meant for" do
      assert Units.resolve("kilometres", :fr) == {:ok, "kilometer"}
      assert Units.resolve("KILOMETROS", :es) == {:ok, "kilometer"}
      # How Switzerland spells it.
      assert Units.resolve("Fuss", :de) == {:ok, "foot"}
    end

    test "never stands in for a name that is spelled exactly" do
      # The simplest identifier wins a shared name, folded or not.
      assert Units.resolve("Wochen", :de) == {:ok, "week"}
      assert Units.resolve("días", :es) == Units.resolve("dias", :es)
    end
  end

  test "a name is read in the reader's language and no other" do
    assert Units.resolve("semaine", :de) == :error
    assert Units.resolve("Woche", :fr) == :error
  end

  test "a regional locale reads its language's names" do
    assert Units.resolve("Jahren", "de-AT") == {:ok, "year"}
    assert Units.resolve("semaines", "fr-CA") == {:ok, "week"}
  end

  describe "English" do
    test "is read in both its spellings" do
      for locale <- [:en, :"en-GB"], name <- ["square meters", "square metres"] do
        assert Units.resolve(name, locale) == {:ok, "square-meter"}
      end
    end

    test "keeps a word that means two things to its own country" do
      assert Units.resolve("gallons", :en) == {:ok, "gallon"}
      assert Units.resolve("gallons", :"en-GB") == {:ok, "gallon-imperial"}
    end

    test "names either country's from the other" do
      for locale <- [:en, :"en-GB", :"en-AU"] do
        assert Units.resolve("US gallons", locale) == {:ok, "gallon"}
        assert Units.resolve("imperial gallons", locale) == {:ok, "gallon-imperial"}
        assert Units.resolve("imp gallon", locale) == {:ok, "gallon-imperial"}
        assert Units.resolve("imperial pints", locale) == {:ok, "pint-imperial"}

        assert Units.resolve("miles per imperial gallon", locale) ==
                 {:ok, "mile-per-gallon-imperial"}
      end
    end

    test "says which of a shared name its country means, and changes no other unit" do
      differ = ~w(cup fluid-ounce gallon mile-per-gallon pint quart)

      for {locale, expected} <- [{:en, []}, {:"en-GB", differ}, {:"en-AU", differ}] do
        changed =
          for name <- Unity.Aliases.all_known_names(),
              {:ok, unit} <- [Unity.Aliases.resolve(name)],
              Units.local(unit, locale) != unit,
              uniq: true,
              do: unit

        assert Enum.sort(changed) == expected
      end
    end

    test "keeps Australia's own cup" do
      assert Units.local("cup", :"en-AU") == "cup-metric"
      assert Units.local("cup", :"en-GB") == "cup-imperial"
      assert Units.local("pint", :"en-AU") == "pint-imperial"
    end
  end

  test "a name written around its number is not kept" do
    assert Units.resolve("beaufort 1", :en) == :error
    assert Units.resolve("大さじ 1", :ja) == :error
    # Here the number is the unit's own.
    assert Units.resolve("liters per 100 kilometers", :en) == {:ok, "liter-per-100-kilometer"}
  end

  test "whatever is in it, a word can be asked whether it opens a longer name" do
    assert Units.opens?("平方", :ja)
    refute Units.opens?("Frühstück", :de)

    for word <- ["", " ", "3", "-", <<255, 254>>] do
      refute Units.opens?(word, :de)
    end
  end

  test "text that names no unit is refused, whatever is in it" do
    for name <- ["", " ", "Abendessen", <<255, 254>>, String.duplicate("a", 5000)] do
      assert Units.resolve(name, :de) == :error
    end
  end

  test "what is not a name opens nothing, and is its own unit" do
    for junk <- [nil, :"", 7, %{}] do
      refute LocalizePad.Almanac.Units.opens?(junk)
      assert LocalizePad.Almanac.Units.local(junk) == junk
    end
  end
end
