defmodule LocalizePad.TokenizerTest do
  use ExUnit.Case, async: true

  alias LocalizePad.{Token, Tokenizer}

  doctest LocalizePad.Token
  doctest LocalizePad.Tokenizer

  defp kinds(input, locale \\ :en) do
    {:ok, tokens} = Tokenizer.tokenize(input, locale: locale)
    Enum.map(tokens, &{&1.kind, &1.value})
  end

  describe "written ordinals" do
    test "a suffix written against the digits makes an ordinal" do
      assert kinds("1st") == [ordinal: 1]
      assert kinds("2nd") == [ordinal: 2]
      assert kinds("3rd") == [ordinal: 3]
      assert kinds("4th") == [ordinal: 4]
      assert kinds("21st") == [ordinal: 21]
      assert kinds("1,000th") == [ordinal: 1000]
    end

    # `st` is Unity's abbreviation for the stone, so the suffix arrives
    # already classified as a unit and the scanner has to take it back.
    # `en-GB` is the sheet's own default locale, and `1st Monday` refused
    # there while `en` was saved by its date scanner claiming the pair first.
    test "a suffix already read as a unit is taken back" do
      assert kinds("1st", :"en-GB") == [ordinal: 1]
      assert kinds("31st", :"en-GB") == [ordinal: 31]
      assert match?([{:ordinal, 1}, {:temporal, _}], kinds("1st Monday", :"en-GB"))
      assert [{:temporal, %{month: 6, day: 1}}] = kinds("1st of June")
    end

    # The stone has to survive, because a British sheet writes it constantly.
    # A space between the digits and the suffix settles the first two, and
    # the suffix English actually gives the number settles the third.
    test "but a weight is still a weight" do
      assert kinds("1 st") == [number: 1, unit: "stone"]
      assert kinds("10 st") == [number: 10, unit: "stone"]
      assert kinds("10st") == [number: 10, unit: "stone"]
      assert kinds("11st") == [number: 11, unit: "stone"]
      assert kinds("2st") == [number: 2, unit: "stone"]
    end
  end

  describe "a day of the month written with of" do
    # The date scanner claims `1st June` as one run of text; the `of` breaks
    # the run, so the three pieces have to be put back together into the same
    # token the run would have produced.
    test "the three pieces become one temporal token" do
      assert [{:temporal, fields}] = kinds("1st of June")
      assert {fields.day, fields.month} == {1, 6}
      assert kinds("1st of June") == kinds("1st June")
    end

    test "a spelled day is read through the lexicon" do
      assert kinds("first of June") == kinds("1st June")
      assert kinds("second of June") == kinds("2nd June")
    end

    # `last` is -1, which `LocalizePad.Temporal` names once the year is known.
    test "the last day joins as a day counted from the end" do
      assert [{:temporal, %{month: 6, day: -1}}] = kinds("last of June")
    end

    test "a day that is no day leaves the pieces apart" do
      assert [{:ordinal, 32}, {:keyword, :of}, {:temporal, _}] = kinds("32nd of June")
      assert [{:ordinal, 0}, {:keyword, :of}, {:temporal, _}] = kinds("0th of June")
      assert [{:word, "end"}, {:keyword, :of}, {:temporal, _}] = kinds("end of June")
    end

    test "and the other readings of the word are left alone" do
      assert [{:percentage, 20}, {:keyword, :of}, {:number, 50}] = kinds("20% of 50")
      assert [{:temporal, _}, {:keyword, :of}, {:temporal, _}] = kinds("4th Thursday of November")
    end
  end

  describe "a day inside a period" do
    # The word `day` is CLDR's unit identifier by the time it reaches the
    # joining pass, so `Tag`, `jour` and `día` are one token to it and the
    # phrase needs no vocabulary of its own.
    test "the word day between the position and the period is part of the run" do
      assert kinds("last day of June") == kinds("last of June")
      assert kinds("first day of June") == kinds("first of June")
      assert [{:temporal, %{month: 6, day: 21}}] = kinds("21st day of June")
    end

    test "and so is the article a locale writes with it" do
      assert [{:temporal, {:period_day, {:month, 0}, -1}}] = kinds("last day of the month")
      assert [{:temporal, {:period_day, {:year, 0}, 1}}] = kinds("first day of the year")
      assert [{:temporal, {:period_day, {:quarter, 0}, -1}}] = kinds("last day of the quarter")
    end

    # The genitive and the contractions, none of them written down anywhere
    # here: a position stands on one side of the run and a period on the
    # other, and nothing in between has to be understood.
    test "in every language we ship" do
      assert [{:temporal, {:period_day, {:month, 0}, -1}}] =
               kinds("letzter Tag des Monats", :de)

      assert [{:temporal, {:period_day, {:month, 0}, -1}}] = kinds("dernier jour du mois", :fr)
      assert [{:temporal, {:period_day, {:month, 0}, -1}}] = kinds("último día del mes", :es)
      assert [{:temporal, {:period_day, {:year, 0}, 1}}] = kinds("erster Tag des Jahres", :de)
      assert [{:temporal, %{month: 6, day: -1}}] = kinds("letzter Tag im Juni", :de)
    end

    # A period the reader pointed at carries no fields to put a day into, so
    # the period and the day travel together to `LocalizePad.Temporal`.
    test "a relative period is a period too" do
      assert [{:temporal, {:period_day, {:month, 0}, -1}}] = kinds("last of this month")
      assert [{:temporal, {:period_day, {:month, 1}, 1}}] = kinds("first day of next month")
      assert [{:temporal, {:period_day, {:month, -1}, -1}}] = kinds("last day of last month")
    end

    # A position is what tells a period the reader is counting inside from a
    # noun they merely wrote, which is why nothing stands between the two
    # words in either of these.
    test "but a period with nothing in front of it is still prose" do
      assert [{:word, "first"}, {:unit, "month"}] = kinds("first month")
      assert [{:word, "last"}, {:unit, "day"}] = kinds("last day")
      assert [{:word, "the"}, {:unit, "month"}] = kinds("the month")
    end

    # A week is the reader's rather than the calendar's, so it is not a period
    # a day is counted inside. See `@periods` in `LocalizePad.Tokenizer`.
    test "and a week is not a period a day sits inside" do
      assert [{:word, "last"}, {:unit, "day"}, {:keyword, :of}, {:word, "the"}, {:unit, "week"}] =
               kinds("last day of the week")
    end

    # The sheet's own default locale is a regional tag, and every lexicon
    # lookup in this pass goes through the language behind it. `find_period/2`
    # read a tag as it stood and so read nothing at all in `en-GB`, which the
    # suite missed because every test passed a base language.
    test "and a regional locale reads it, as the sheet's default is one" do
      assert kinds("last day of the month", :"en-GB") == kinds("last day of the month")
      assert kinds("last day of the month", :"en-AU") == kinds("last day of the month")
      assert kinds("letzter Tag des Monats", :"de-AT") == kinds("letzter Tag des Monats", :de)
    end

    # Only a word with no reading, and the one keyword that is a genitive.
    # Every other keyword means something where it stands — `to` bounds a
    # span, `after` and `before` shift a date, `per` divides — and stepping
    # over one turned `1st to June` into the first of June.
    test "and a keyword that carries a role is not a word to step over" do
      assert [{:ordinal, 1}, {:keyword, :to}, {:temporal, fields}] = kinds("1st to June")
      refute Map.has_key?(fields, :day)

      assert [{:word, "last"}, {:keyword, :to}, {:temporal, _}] = kinds("last to June")
    end

    # A line that says `every` is asking for a series, and one date in place
    # of it answers a question nobody asked. `every 1st of June` was claimed
    # before this gate existed, the `every` falling on the floor.
    test "and a line that says every is left for the recurrence matcher" do
      assert [{:word, "every"}, {:word, "last"}, {:unit, "day"} | _] =
               kinds("every last day of the month")

      assert [{:word, "every"}, {:ordinal, 1}, {:keyword, :of}, {:temporal, _}] =
               kinds("every 1st of June")

      assert [{:word, "jeden"}, {:word, "letzten"}, {:unit, "day"} | _] =
               kinds("jeden letzten Tag des Monats", :de)
    end
  end

  describe "a day of the month written without of" do
    # German and French have no other form — neither writes `of` — so a
    # spelled day reaches this clause or nowhere.
    test "a spelled day joins the month it stands beside" do
      assert kinds("twenty-first June") == kinds("21st June")
      assert kinds("first June") == kinds("1st June")
      assert [{:temporal, %{month: 6, day: 21}}] = kinds("einundzwanzigster Juni", :de)
      assert [{:temporal, %{month: 6, day: 21}}] = kinds("vingt-et-unième juin", :fr)
    end

    # The written day needs none of this: the scanner claims `21st June`
    # whole, which is why only the spelled form was ever unread.
    test "while a written day was already one token" do
      assert [{:temporal, %{month: 6, day: 21}}] = kinds("21st June")
    end

    # The preposition is the whole difference. `last of June` is the 30th;
    # `last June` is the June of last year, which nothing reads yet — and
    # answering it as a day would be a confident wrong date rather than a
    # dropped word.
    test "but the last day needs the preposition" do
      assert [{:word, "last"}, {:temporal, fields}] = kinds("last June")
      refute Map.has_key?(fields, :day)

      assert [{:word, "letzten"}, {:temporal, _}] = kinds("letzten Juni", :de)
    end

    # A weekday is not a month, so the ordinal in front of one is a position
    # and the line is a recurrence.
    test "and a weekday is not a month" do
      assert [{:word, "third"}, {:temporal, _}, {:keyword, :of}, {:temporal, _}] =
               kinds("third Monday of June")
    end
  end

  describe "numbers" do
    test "reads a bare integer" do
      assert kinds("42") == [number: 42]
    end

    test "reads a float" do
      assert kinds("9.8") == [number: 9.8]
    end

    test "reads grouping separators using the locale's own symbols" do
      assert kinds("1,234.5") == [number: 1234.5]
    end

    test "the same digits read differently in a locale that swaps the separators" do
      assert kinds("1.234,5", :de) == [number: 1234.5]
      assert kinds("1.234,5", :en) == [{:number, 1.234}, {:operator, :comma}, {:number, 5}]
    end

    test "reads underscore digit separators" do
      assert kinds("1_000_000") == [number: 1_000_000]
    end
  end

  describe "units" do
    test "resolves a plural unit name to its CLDR identifier" do
      assert kinds("3 meters") == [number: 3, unit: "meter"]
    end

    test "resolves abbreviations" do
      assert kinds("3 kg") == [number: 3, unit: "kilogram"]
      assert kinds("60 mph") == [number: 60, unit: "mile-per-hour"]
    end

    test "compound units arrive as unit-operator-unit for the parser to assemble" do
      assert kinds("9.8 m/s") == [number: 9.8, unit: "meter", operator: :divide, unit: "second"]
    end
  end

  describe "a word the dictionary keeps whole" do
    # A language written without word spaces is segmented by ICU's dictionary,
    # and `日前` ("days before") is a word in it — as are `年前`, `日後` and
    # `年後`. That is correct segmentation and the wrong tokens: a notepad
    # reads `3日前` as a quantity and a direction, and one token carrying both
    # is neither, so the line answered `3` with the direction lost inside a
    # noise token.
    test "splits a direction glued behind a unit name" do
      assert kinds("3日前", :ja) == [number: 3, unit: "day", keyword: :before]
      assert kinds("3日後", :ja) == [number: 3, unit: "day", keyword: :after]
      assert kinds("3年前", :ja) == [number: 3, unit: "year", keyword: :before]
      assert kinds("3年後", :ja) == [number: 3, unit: "year", keyword: :after]
    end

    # These four were the only ones glued. `ヶ月前` and `時間前` are not
    # dictionary words, so they always split on their own, which is what made
    # the gap look arbitrary rather than like one rule misfiring.
    test "and leaves the spellings that were never glued alone" do
      assert kinds("3ヶ月前", :ja) == [number: 3, unit: "month", keyword: :before]
      assert kinds("3時間前", :ja) == [number: 3, unit: "hour", keyword: :before]
      assert kinds("3週間前", :ja) == [number: 3, unit: "week", keyword: :before]
    end

    # A piece that already names a unit is never taken apart, however it
    # decomposes. `光年` is a light-year, and also `光` and `年`, two units in
    # their own right.
    test "but never splits a word that is itself a unit" do
      assert kinds("3光年", :ja) == [number: 3, unit: "light-year"]
    end

    # Nothing is split on a particle. `の` opens the phrase after the unit and
    # is no part of the word before it, so a split there would invent a
    # boundary rather than restore one — and `日の出` is a sunrise, which the
    # sky has to keep seeing whole.
    test "and splits nothing on a particle" do
      assert kinds("日の出", :ja) == [word: "日の出"]
    end
  end

  describe "operators" do
    test "reads arithmetic operators" do
      assert kinds("2 + 2") == [number: 2, operator: :plus, number: 2]
      assert kinds("2 * 2") == [number: 2, operator: :times, number: 2]
      assert kinds("2 ^ 2") == [number: 2, operator: :power, number: 2]
    end

    test "reads the typographic multiplication and division signs" do
      assert kinds("2 × 2") == [number: 2, operator: :times, number: 2]
      assert kinds("2 ÷ 2") == [number: 2, operator: :divide, number: 2]
    end

    test "reads a multi-character operator without splitting its prefix" do
      assert kinds("2 ** 3") == [number: 2, operator: :power, number: 3]
    end

    test "reads parentheses and assignment" do
      assert kinds("(1)") == [operator: :lparen, number: 1, operator: :rparen]
      assert kinds("cost = 5") == [word: "cost", operator: :assign, number: 5]
    end
  end

  describe "keywords" do
    test "reads the conversion keyword in each of its spellings" do
      assert kinds("3 m to ft") == [number: 3, unit: "meter", keyword: :to, unit: "foot"]
      assert kinds("3 m as ft") == [number: 3, unit: "meter", keyword: :to, unit: "foot"]
      assert kinds("3 m -> ft") == [number: 3, unit: "meter", keyword: :to, unit: "foot"]
    end

    test "reads the division keyword" do
      assert kinds("99 per week") == [number: 99, keyword: :per, unit: "week"]
    end
  end

  describe "ambiguity" do
    test "'in' reports both the conversion keyword and the inch unit" do
      {:ok, [_number, token]} = Tokenizer.tokenize("3 in", locale: :en)

      assert token.kind == :keyword
      assert token.value == :to
      assert Token.as(token, :unit) == {:ok, "inch"}
      assert Token.is?(token, :unit)
    end

    test "an unambiguous keyword carries no unit reading" do
      {:ok, [_number, _unit, token, _target]} = Tokenizer.tokenize("3 m to ft", locale: :en)

      assert Token.as(token, :unit) == :error
    end
  end

  describe "prose tolerance" do
    test "words with no arithmetic meaning survive as :word rather than failing" do
      assert kinds("19 for breakfast + 22 for the uber") == [
               {:number, 19},
               {:word, "for"},
               {:word, "breakfast"},
               {:operator, :plus},
               {:number, 22},
               {:word, "for"},
               {:word, "the"},
               {:word, "uber"}
             ]
    end

    test "a currency marker binds to its amount and the prose still falls away" do
      assert [
               {:money, _breakfast},
               {:word, "for"},
               {:word, "breakfast"},
               {:operator, :plus},
               {:money, _uber},
               {:word, "for"},
               {:word, "the"},
               {:word, "uber"}
             ] = kinds("$19 for breakfast + $22 for the uber")
    end

    test "an empty line tokenizes to nothing" do
      assert kinds("") == []
    end

    test "a line of pure prose tokenizes without error" do
      assert {:ok, _tokens} = Tokenizer.tokenize("just some thoughts here", locale: :en)
    end

    test "an unknown locale does not raise" do
      assert {:ok, _tokens} = Tokenizer.tokenize("2 + 2", locale: :"zz-nonsense")
    end
  end

  describe "source spans" do
    defp spans(source, locale \\ :en) do
      {:ok, tokens} = Tokenizer.tokenize(source, locale: locale)

      Enum.map(tokens, fn
        %{start: nil} = token -> {token.kind, :unplaced}
        token -> {token.kind, binary_part(source, token.start, token.length)}
      end)
    end

    test "every token slices back to the text it was read from" do
      assert spans("19 + 22 kg") == [
               {:number, "19"},
               {:operator, "+"},
               {:number, "22"},
               {:unit, "kg"}
             ]
    end

    test "a number keeps the width of what was typed, not of what it parsed to" do
      # `02` and `2` are the same value and different text. The value cannot
      # tell them apart, so the span is measured rather than reconstructed —
      # an editor highlighting two characters here must cover both.
      assert spans("02 + 1.50") == [
               {:number, "02"},
               {:operator, "+"},
               {:number, "1.50"}
             ]
    end

    test "a token built from several covers all of them" do
      assert spans("@2 + 20% of 3rd") == [
               {:line_ref, "@2"},
               {:operator, "+"},
               {:percentage, "20%"},
               {:keyword, "of"},
               {:ordinal, "3rd"}
             ]
    end

    test "money covers its symbol or code as well as its amount" do
      assert spans("$19 + 22 EUR") == [
               {:money, "$19"},
               {:operator, "+"},
               {:money, "22 EUR"}
             ]
    end

    test "a multi-word zone is covered whole" do
      assert {:temporal, "5pm New York"} in spans("9am to 5pm New York")
    end

    test "spans run forward and never overlap" do
      {:ok, tokens} =
        Tokenizer.tokenize("$19 for breakfast + 22 EUR at 20% on 3/7/2026", locale: :en)

      placed = Enum.reject(tokens, &(&1.start == nil))

      assert length(placed) == length(tokens)

      placed
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.each(fn [before, following] ->
        assert before.start + before.length <= following.start,
               "#{inspect(before.source)} overruns #{inspect(following.source)}"
      end)
    end

    test "offsets are bytes, so multi-byte text still slices cleanly" do
      # A `€` is three bytes and a `—` is three more. Measuring in characters
      # here would place every token after the first one adrift.
      assert spans("€19 + 22") == [
               {:money, "€19"},
               {:operator, "+"},
               {:number, "22"}
             ]

      assert spans("1,2345 kilomètres", :fr) == [
               {:number, "1,2345"},
               {:unit, "kilomètres"}
             ]
    end

    test "adjacent numbers are left unplaced rather than guessed at" do
      # `2026-07-03` scans as `[2026, -7, -3]` — the hyphens read as signs, not
      # separators — so three numbers arrive with no text between them. Nothing
      # can say where `-07` ends and `-03` begins, so none of them is placed.
      #
      # The earlier version asserted numbers were never adjacent and sliced past
      # the end of the line when they were, which *raised* from a tokenizer that
      # is documented never to fail.
      assert spans("-1-2-3") == [{:number, :unplaced}, {:number, :unplaced}, {:number, :unplaced}]
    end

    test "no line can produce a span outside itself" do
      for {source, locale} <- [
            {"2026-07-03は平日", :ja},
            {"-1-2-3-4-5", :en},
            {"1-2-3", :en},
            {"", :en},
            {"-5 -3 apples", :en}
          ] do
        {:ok, tokens} = Tokenizer.tokenize(source, locale: locale)

        for token <- tokens, is_integer(token.start) do
          assert token.start >= 0

          assert token.start + token.length <= byte_size(source),
                 "#{inspect(source)} placed #{inspect(token.source)} out of range"
        end
      end
    end

    test "a line of prose places its words too" do
      # `a` arrives as a keyword rather than a word — it is the CLDR
      # abbreviation for `year`. It is still placed, which is what matters
      # here; what stops it becoming a value is the parser, not the span.
      assert spans("just a thought") == [
               {:word, "just"},
               {:keyword, "a"},
               {:word, "thought"}
             ]
    end
  end

  describe "a period named relative to today" do
    # The words of the phrase are each ordinary on their own — `this` is a
    # word, `month` a unit — so they are rejoined before classification, and
    # the phrase reaches the lexicon as one string.
    test "is one temporal token, not its words" do
      assert kinds("this month") == [temporal: {:deictic, {:month, 0}}]
      assert kinds("next year") == [temporal: {:deictic, {:year, 1}}]
      assert kinds("last quarter") == [temporal: {:deictic, {:quarter, -1}}]
    end

    test "in a locale that writes it in three words" do
      assert kinds("le trimestre prochain", :fr) == [temporal: {:deictic, {:quarter, 1}}]
      assert kinds("el mes pasado", :es) == [temporal: {:deictic, {:month, -1}}]
      assert kinds("letzten Monat", :de) == [temporal: {:deictic, {:month, -1}}]
    end

    # And in one that writes it without spaces, where the segmenter hands the
    # pieces back separately: 今四半期 arrives as 今, which is `now` in its own
    # right, beside the unit 四半期.
    test "and in a locale that writes it without spaces" do
      assert kinds("今月", :ja) == [temporal: {:deictic, {:month, 0}}]
      assert kinds("今四半期", :ja) == [temporal: {:deictic, {:quarter, 0}}]
      assert kinds("前四半期", :ja) == [temporal: {:deictic, {:quarter, -1}}]
    end

    # Only a period is rejoined. A named day is one word already, and pushing
    # a run of one together would let `to` and `day` become a date.
    test "without making a date out of two words that spell one" do
      assert kinds("to day") == [keyword: :to, unit: "day"]
      assert kinds("today") == [temporal: {:deictic, :today}]
    end

    # The period has to stay a unit where the line is asking how often.
    test "and without taking the period out of a line that needed it" do
      assert kinds("every month") == [word: "every", unit: "month"]
      assert kinds("every 2 weeks") == [word: "every", number: 2, unit: "week"]
    end
  end

  describe "a unit named in several words" do
    defp converted(line, locale) do
      line = line |> LocalizePad.Sheet.new(locale: locale) |> Map.fetch!(:lines) |> List.last()

      line.formatted
    end

    test "is one token that covers all of it" do
      {:ok, [_three, unit]} = Tokenizer.tokenize("3 square meters", locale: :en)

      assert {unit.kind, unit.value, unit.source} == {:unit, "square-meter", "square meters"}
      assert {unit.start, unit.length} == {2, 13}
    end

    test "is not the unit its first word names" do
      assert converted("3 mètres carrés en pieds carrés", :fr) == "32,291731\u00A0pieds carrés"
      assert converted("3 millas náuticas en kilómetros", :es) == "5,556 kilómetros"
      assert converted("2 cups imperial in milliliters", :en) == "568.26125 milliliters"
      assert converted("35 degrees Celsius in Fahrenheit", :en) == "95 degrees Fahrenheit"
    end

    test "is read when Japanese writes it without a space" do
      assert converted("3 平方フィートを平方メートルで", :ja) == "0.278709 平方メートル"
      assert converted("100キロメートル毎時をマイル毎時で", :ja) == "時速 62.137119 マイル"
    end

    test "is read in either spelling of English, and in English on any sheet" do
      for locale <- [:en, :"en-GB", :"en-AU"], line <- ["3 square meters", "3 square metres"] do
        assert converted(line <> " in square feet", locale) == "32.291731 square feet"
      end

      assert converted("3 square meters in square feet", :de) == "32,291731 Quadratfuß"
    end

    test "may hold a number or an operator word" do
      assert converted("7 litres aux 100 km", :fr) == "7 litres aux 100 km"
      assert converted("60 miles per hour * 2 hours", :en) == "120 miles"
      assert converted("100 EUR per square metre * 20 square metres", :en) == "€2,000.00"
    end

    test "gives way to a variable of the same name" do
      assert converted("square feet = 120\nsquare feet * 2", :en) == "240"
    end

    test "does not begin with an operator word" do
      {:ok, tokens} = Tokenizer.tokenize("10% of glucose", locale: :en)

      assert Enum.any?(tokens, &(&1.kind == :keyword and &1.value == :of))
    end
  end

  describe "a measure that Britain and America share the name of" do
    test "is the reader's own, however it is written" do
      for line <- ["3 gallons in litres", "3 gal in litres", "3 gallon in litres"] do
        assert converted(line, :"en-GB") == "13.63827 litres"
        assert converted(line, :"en-AU") == "13.63827 litres"
        assert converted(line, :en) == "11.356235 liters"
      end

      assert converted("1 pt in ml", :"en-GB") == "568.26125 millilitres"
      assert converted("8 pints in gallons", :"en-GB") == "1 gallon"
      assert converted("1 cup in ml", :"en-AU") == "250 millilitres"
    end

    test "is the answer's unit too" do
      assert converted("10 litres in gallons", :"en-GB") == "2.199692 gallons"
      assert converted("1.80 GBP per litre in gallons", :"en-GB") == "£8.18/gallon"
    end

    test "can be the other country's when the line says so" do
      assert converted("3 US gallons in litres", :"en-GB") == "11.356235 litres"
      assert converted("3 imperial gallons in liters", :en) == "13.63827 liters"
    end

    test "leaves an everyday word to its line" do
      assert converted("2 cups", :"en-GB") == "2"
    end
  end

  test "text that is not valid UTF-8 is tokenized and does not raise" do
    assert {:ok, [_ | _]} = Tokenizer.tokenize(<<"2 + 2 ", 0xFF>>, locale: :en)
  end

  # Unity's aliases have one gallon, and Almanac says which the reader means.
  test "only the units two countries share a name for depend on the country" do
    differ = ~w(cup fluid-ounce gallon mile-per-gallon pint quart)

    for {locale, expected} <- [{:en, []}, {:"en-GB", differ}, {:"en-AU", differ}] do
      changed =
        for name <- Unity.Aliases.all_known_names(),
            {:ok, unit} <- [Unity.Aliases.resolve(name)],
            Almanac.Units.local(unit, locale) != unit,
            uniq: true,
            do: unit

      assert Enum.sort(changed) == expected
    end
  end
end
