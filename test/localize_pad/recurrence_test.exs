defmodule LocalizePad.RecurrenceTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Sheet
  alias LocalizePad.Temporal.Recurrence

  doctest LocalizePad.Temporal.Recurrence

  defp rule(source, locale \\ :en) do
    {:ok, tokens} = LocalizePad.Tokenizer.tokenize(source, locale: locale)
    {:ok, {:recurrence, rule, _from}} = Recurrence.match(tokens, locale: locale)
    rule
  end

  # Whether the matcher claims the line at all, which is the question where a
  # phrase should not be a recurrence. `rule/2` cannot ask it: it matches
  # `{:ok, _}` and would fail with no answer about why.
  defp matched(source, locale \\ :en) do
    {:ok, tokens} = LocalizePad.Tokenizer.tokenize(source, locale: locale)

    Recurrence.match(tokens, locale: locale)
  end

  defp dates(source, options \\ []) do
    [line] = Sheet.new(source, Keyword.put_new(options, :locale, :en)).lines

    case line.value do
      %Tempo{form: {:all, _members}} = set ->
        set
        |> Tempo.IntervalSet.members()
        |> Enum.map(&(&1 |> Tempo.Interval.from() |> Tempo.to_date() |> elem(1)))

      other ->
        other
    end
  end

  describe "compiling phrases to RFC 5545 rules" do
    # Nothing about recurrence is implemented here — the whole job is turning
    # English into a rule Tempo already understands.
    test "a weekly weekday" do
      assert rule("every Monday") == "FREQ=WEEKLY;BYDAY=MO;COUNT=5"
    end

    test "a day of the month that must fall on a weekday" do
      # `BYDAY` filters rather than selects once `BYMONTHDAY` is present, which
      # is what makes this "the 13th, but only Fridays".
      assert rule("every Friday the 13th") == "FREQ=MONTHLY;BYMONTHDAY=13;BYDAY=FR;COUNT=5"
    end

    test "an ordinal weekday of a named month" do
      assert rule("4th Thursday of November") == "FREQ=YEARLY;BYMONTH=11;BYDAY=4TH;COUNT=5"
    end

    test "a spelled ordinal reads the same as a written one" do
      assert rule("fourth Thursday of November") == rule("4th Thursday of November")
    end

    test "the last weekday of the month" do
      assert rule("last weekday of every month") ==
               "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=5"
    end

    test "a stated year bounds the rule instead of counting occurrences" do
      assert rule("every Friday the 13th in 2027") =~ "UNTIL=2027-12-31"
    end
  end

  describe "where the ordinal sits decides what it means" do
    # `4th Thursday` puts the ordinal before the weekday and means the fourth
    # one; `Friday the 13th` puts it after and means the 13th day of the month.
    test "before the weekday is a position" do
      assert rule("2nd Tuesday of every month") == "FREQ=MONTHLY;BYDAY=2TU;COUNT=5"
    end

    test "after the weekday is a day of the month" do
      assert rule("every Friday the 13th") =~ "BYMONTHDAY=13"
    end
  end

  describe "the working week" do
    # Monday to Friday, which is neither the plain period beside the marker —
    # that would give five consecutive dates, the weekend among them — nor one
    # named weekday.
    test "a word that names the working days on its own" do
      assert rule("every workday") == "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;COUNT=5"
      assert rule("every weekday") == "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;COUNT=5"
    end

    # `business` and `working` qualify a day rather than naming one, and are
    # read from the one word, exactly as `ouvrable` and `laborable` are.
    test "and one that qualifies a day" do
      assert rule("every business day") =~ "BYDAY=MO,TU,WE,TH,FR"
      assert rule("every working day") =~ "BYDAY=MO,TU,WE,TH,FR"
    end

    test "every locale says it" do
      assert rule("jeden Werktag", :de) =~ "BYDAY=MO,TU,WE,TH,FR"
      assert rule("jeden Arbeitstag", :de) =~ "BYDAY=MO,TU,WE,TH,FR"
      assert rule("chaque jour ouvrable", :fr) =~ "BYDAY=MO,TU,WE,TH,FR"
      assert rule("tous les jours ouvrables", :fr) =~ "BYDAY=MO,TU,WE,TH,FR"
      assert rule("cada día laborable", :es) =~ "BYDAY=MO,TU,WE,TH,FR"
      assert rule("todos los días laborables", :es) =~ "BYDAY=MO,TU,WE,TH,FR"
      assert rule("毎平日", :ja) =~ "BYDAY=MO,TU,WE,TH,FR"
    end

    # The weekend left out is the whole point of the rule, and what the plain
    # period beside the marker got wrong — it gave five consecutive dates.
    # Asserted as the property rather than as a fixed list, so it holds
    # whatever day the suite runs on.
    test "and the dates skip the weekend" do
      days = Enum.map(dates("every workday"), &Date.day_of_week/1)

      assert length(days) == 5
      assert Enum.all?(days, &(&1 in 1..5))
    end

    # Without a marker there is nothing to say how often, so these stay what
    # they were: a count, and a question about one day.
    test "but a working day named without a marker is not a series" do
      assert match?(:error, matched("workdays"))
      assert match?(:error, matched("平日", :ja))
      assert match?(:error, matched("workdays from April 12, 2026 to June 15, 2026"))
    end

    # These words qualify a day and nothing else, so a line naming a longer
    # period is prose. `every business month` was wrong this way before the
    # working week had a rule at all — `business` was already vocabulary — so
    # it is the clause that decides, not which words the lexicon holds.
    test "nor is a working anything-else" do
      assert match?(:error, matched("every working month"))
      assert match?(:error, matched("every business month"))
      assert match?(:error, matched("every weekday month"))
      assert match?(:error, matched("every working week"))
    end
  end

  describe "a position no month can hold" do
    # The first to the fifth, or backwards from the last to the fifth-last.
    test "a position within the month is read" do
      assert rule("1st Monday") =~ "BYDAY=1MO"
      assert rule("5th Friday") =~ "BYDAY=5FR"
      assert rule("last Monday") =~ "BYDAY=-1MO"
    end

    # RFC 5545 takes the number without complaint and answers with no dates at
    # all, so these showed an empty answer and said nothing about why.
    #
    # `:error` is also what proves the refusal does not fall through to the
    # clauses that read no ordinal: those would answer `{:ok, _}` with every
    # Monday, and every Thursday in November.
    test "and one beyond it is refused rather than answered emptily" do
      assert match?(:error, matched("6th Monday"))
      assert match?(:error, matched("21st Monday"))
      assert match?(:error, matched("31st Monday"))
      assert match?(:error, matched("6th Thursday of November"))
      assert match?(:error, matched("21st Thursday of November"))
    end

    # A day of the month is not a position, and runs to thirty-one.
    test "but a day of the month is untouched" do
      assert rule("every Friday the 13th") =~ "BYMONTHDAY=13"
      assert rule("every Friday the 31st") =~ "BYMONTHDAY=31"
    end

    # `BYSETPOS` counts weekdays rather than one weekday's turns, so a month
    # holds twenty-odd of them and six is an ordinary position there.
    test "nor is a position among all the weekdays bounded the same way" do
      assert rule("6th weekday of every month") =~ "BYSETPOS=6"
      assert rule("last weekday of every month") =~ "BYSETPOS=-1"
    end
  end

  describe "the dates themselves" do
    test "Friday the 13th in 2027 happens exactly once" do
      assert dates("every Friday the 13th in 2027") == [~D[2027-08-13]]
    end

    test "Thanksgiving" do
      # Read from a stated day rather than from today. The phrase names no
      # year, so it answers with the next four Thanksgivings — and on any day
      # after 26 November 2026 the first of them is 2027's. Asserting on
      # today's answer is asserting about the month the suite is run in, which
      # is how a trip test came to pass in August and fail in September.
      assert [~D[2026-11-26], ~D[2027-11-25] | _rest] =
               occurrences_on("4th Thursday of November", ~D[2026-09-02])
    end
  end

  describe "a stated month" do
    # `every Monday in June 2026` answered with the next five Mondays from
    # today, ignoring both the month and the year. It was not empty and it did
    # not raise — it was five plausible dates answering a question nobody had
    # asked, which is the kind that goes unnoticed.
    test "bounds the recurrence to that month" do
      assert dates("every Monday in June 2026") == [
               ~D[2026-06-01],
               ~D[2026-06-08],
               ~D[2026-06-15],
               ~D[2026-06-22],
               ~D[2026-06-29]
             ]
    end

    test "and its year comes with it, even though the scanner claimed both" do
      # `June 2026` reaches the rule builder as one temporal token rather than
      # as a month word beside a number, which is why the year was invisible.
      assert [~D[2027-03-02] | _rest] = dates("every Tuesday in March 2027")
    end

    test "a month with no year means the next one" do
      assert [%Date{month: 6} | _rest] = dates("every Monday in June")
    end

    test "and a phrase naming no month still counts from today" do
      # The repair must not reach the phrases it was not written for.
      assert [first | _rest] = dates("every Monday")
      assert Date.compare(first, Date.utc_today()) in [:gt, :eq]
    end

    test "in the reader's language too" do
      assert [~D[2026-06-01] | _rest] = dates("jeden Montag im Juni 2026", locale: :de)
    end
  end

  describe "the day the question is asked on" do
    # A rule naming its own month is the same rule whichever day it is read on,
    # and these pin that rather than leaving it to whatever date the suite
    # happens to run. Both of these answered *nothing at all* before: the
    # expansion built each candidate from the starting day of the month, so a
    # question asked on the 31st looked for the 31st of November.
    defp occurrences_on(source, reference) do
      {:ok, tokens} = LocalizePad.Tokenizer.tokenize(source, locale: :en)

      {:ok, {:recurrence, rule, from}} =
        Recurrence.match(tokens, locale: :en, reference_date: reference)

      {:ok, set} = Recurrence.occurrences(rule, from)

      set
      |> Tempo.IntervalSet.members()
      |> Enum.map(&(&1 |> Tempo.Interval.from() |> Tempo.to_date() |> elem(1)))
    end

    test "a November rule is answerable on the 31st of a month" do
      assert [~D[2026-11-26] | _rest] = occurrences_on("4th Thursday of November", ~D[2026-08-31])
      assert [~D[2026-11-26] | _rest] = occurrences_on("4th Thursday of November", ~D[2026-01-31])
    end

    test "and a February rule on the 29th, 30th and 31st alike" do
      # February is the strict case: every day past the 28th breaks it, so this
      # was wrong on three days a month rather than one.
      for reference <- [~D[2026-03-29], ~D[2026-03-30], ~D[2026-03-31]] do
        assert [~D[2027-02-09] | _rest] = occurrences_on("2nd Tuesday of February", reference)
      end
    end

    test "while a rule with no month of its own still counts from the day asked" do
      # The repair must not reach rules it was not written for: a weekly rule
      # starts on the day the reader asked, not three days earlier.
      assert [~D[2026-08-31] | _rest] = occurrences_on("every Monday", ~D[2026-08-31])
    end
  end

  describe "not everything with a number is a recurrence" do
    test "ordinary arithmetic is untouched" do
      assert dates("2 + 2") == 4
    end

    test "a single date is not a recurrence" do
      assert dates("10 June") |> is_struct(Tempo)
    end

    test "date arithmetic is not a recurrence" do
      assert dates("June 12, 2026 + 3 weeks") |> is_struct(Tempo)
    end

    # Naming one occasion is not naming a recurrence. These claimed the line
    # and answered with Mondays until 2026-12-15, because the word `month`
    # ends in `th` and a trailing ordinal suffix was trimmed before every
    # name lookup, leaving `mon` — CLDR's abbreviation for Monday.
    #
    # They reach the matcher all the same, since `last` and `first` are
    # positions it reads, and that is why a period repeats only when the line
    # says so: without the marker there is nothing to tell `last month` from
    # `every month`, and it would answer monthly.
    test "a period named without a marker is not a recurrence" do
      assert match?(:error, matched("last month"))
      assert match?(:error, matched("first month"))
      assert match?(:error, matched("last week"))
      assert match?(:error, matched("last year"))
      assert match?(:error, matched("last day of the month"))
    end

    # Between the marker and the period may stand a count and nothing else. A
    # word the lexicon cannot read stops the line rather than being stepped
    # over, so `every single day` does not answer daily.
    test "nor is a period behind a word that says nothing about how often" do
      assert match?(:error, matched("every single day"))
      assert match?(:error, matched("every working month"))
    end

    # One is what a period already means and there is no `every first week`,
    # so an interval starts at two. `last` is -1, a position rather than a
    # count, and the same floor keeps it out.
    test "and a position below two is no interval" do
      assert match?(:error, matched("every first week"))
      assert match?(:error, matched("every last week"))
    end
  end

  describe "a period that repeats" do
    test "a bare period repeats at its own frequency" do
      assert rule("every day") == "FREQ=DAILY;COUNT=5"
      assert rule("every week") == "FREQ=WEEKLY;COUNT=5"
      assert rule("every month") == "FREQ=MONTHLY;COUNT=5"
      assert rule("every year") == "FREQ=YEARLY;COUNT=5"
    end

    # RFC 5545 has no frequency for these, so each is a longer interval of
    # one it does have.
    test "a period RFC 5545 cannot name is an interval of one it can" do
      assert rule("every quarter") == "FREQ=MONTHLY;INTERVAL=3;COUNT=5"
      assert rule("every decade") == "FREQ=YEARLY;INTERVAL=10;COUNT=5"
    end

    test "and a count in front of the period spaces the occurrences out" do
      assert rule("every 2 weeks") == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("every 6 months") == "FREQ=MONTHLY;INTERVAL=6;COUNT=5"
    end

    # The count multiplies whatever the period already carries.
    test "including a period that is already an interval" do
      assert rule("every 2 quarters") == "FREQ=MONTHLY;INTERVAL=6;COUNT=5"
    end

    # The period is CLDR's unit identifier, so no word of any locale is
    # written in the matcher and the dates are the same in all of them.
    test "the period is read from CLDR, so every locale says it" do
      assert rule("jeden Monat", :de) == "FREQ=MONTHLY;COUNT=5"
      assert rule("chaque mois", :fr) == "FREQ=MONTHLY;COUNT=5"
      assert rule("cada mes", :es) == "FREQ=MONTHLY;COUNT=5"
      assert rule("jede Woche", :de) == "FREQ=WEEKLY;COUNT=5"
    end

    # Japanese joins the marker to the period, so `毎月` is "every month" in
    # one word with no unit beside it. The pairing is authored in the lexicon
    # and resolves to the same CLDR identifier, so the rule is identical.
    test "Japanese writes the marker and the period as one word" do
      assert rule("毎月", :ja) == "FREQ=MONTHLY;COUNT=5"
      assert rule("毎週", :ja) == "FREQ=WEEKLY;COUNT=5"
      assert rule("毎日", :ja) == "FREQ=DAILY;COUNT=5"
      assert rule("毎年", :ja) == "FREQ=YEARLY;COUNT=5"
    end

    # A phrase that says more than how often keeps the richer reading, which
    # is what puts the period rule last. Each of these names a period too.
    test "but a weekday or a position still wins" do
      assert rule("last weekday of every month") ==
               "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=5"

      assert rule("2nd Tuesday of every month") == "FREQ=MONTHLY;BYDAY=2TU;COUNT=5"
      assert rule("毎月第2火曜日", :ja) == "FREQ=MONTHLY;BYDAY=2TU;COUNT=5"
    end

    # Nothing shorter than a day: the phrase is counted from a date with no
    # time of day in it, so there is nothing for an hour to count from.
    test "and nothing shorter than a day repeats at all" do
      assert match?(:error, matched("every hour"))
      assert match?(:error, matched("every minute"))
    end
  end

  describe "how far apart the occurrences fall" do
    # `other` is the one word here with no number in it, so English is the
    # one locale that authors anything.
    test "an idiom with no number in it" do
      assert rule("every other week") == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("every alternate month") == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
    end

    # Everything else is the locale's own spelling of a number, which CLDR
    # supplies: the cardinal for how many, the ordinal for which one. Both
    # mean the same spacing, so all three forms give one rule.
    test "or the locale's own spelling of the number" do
      assert rule("every two weeks") == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("every second week") == rule("every two weeks")
      assert rule("every 2 weeks") == rule("every two weeks")
      assert rule("every third day") == "FREQ=DAILY;INTERVAL=3;COUNT=5"
    end

    # `second` is a unit of time as well as a position, so the tokenizer
    # hands it over as a unit. What the lexicon reads is the surface form,
    # whatever kind of token it arrived in — and `every second week` used to
    # answer `604,800 square-second`, the two units multiplied.
    test "even where the spelling is also a unit" do
      assert rule("every second week") == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("cada segundo mes", :es) == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
    end

    test "and every locale says it its own way" do
      assert rule("jeden zweiten Monat", :de) == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
      assert rule("alle zwei Wochen", :de) == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("cada dos meses", :es) == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
    end

    # Japanese writes marker, period and interval as one word: 毎 is "every"
    # and 隔 is "every other", each pairing the same four periods.
    test "Japanese writes all of it as one word" do
      assert rule("隔週", :ja) == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("隔月", :ja) == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
      assert rule("隔日", :ja) == "FREQ=DAILY;INTERVAL=2;COUNT=5"
      assert rule("隔年", :ja) == "FREQ=YEARLY;INTERVAL=2;COUNT=5"
    end

    # The count multiplies what the period already carries, so this stays
    # true of a period that is itself an interval.
    test "a spelled count multiplies an interval period too" do
      assert rule("every two quarters") == "FREQ=MONTHLY;INTERVAL=6;COUNT=5"
    end
  end

  describe "a regional tag reads its language's vocabulary" do
    # `en-GB` is the sheet's own default locale and has no authored
    # vocabulary of its own, so every lookup goes to English's. The period
    # reader was given the tag as it stands and so found nothing: `every
    # second week` was read in `en` and nowhere else.
    test "a period and its interval are read under a regional tag" do
      assert rule("every month", :"en-GB") == "FREQ=MONTHLY;COUNT=5"
      assert rule("every second week", :"en-GB") == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("every third day", :"en-GB") == "FREQ=DAILY;INTERVAL=3;COUNT=5"
      assert rule("every other week", :"en-AU") == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
    end

    # `st` is the stone, so `1st` reached the matcher as a weight and the
    # phrase refused. English was saved only by its date scanner claiming
    # `1st Monday` whole before the ordinal scanner ran — `en-GB` was not.
    test "a written ordinal reads the same under a regional tag" do
      assert rule("1st Monday", :"en-GB") == "FREQ=MONTHLY;BYDAY=1MO;COUNT=5"
      assert rule("1st Monday") == "FREQ=MONTHLY;BYDAY=1MO;COUNT=5"
      assert rule("3rd Wednesday", :"en-GB") == "FREQ=MONTHLY;BYDAY=3WE;COUNT=5"
    end
  end

  describe "a marker written as two words" do
    # `tous` and `todos` mean "every" only with the definite article behind
    # them, so the pair is the marker and nothing stands between it and the
    # period after all.
    test "French marks a period with the article" do
      assert rule("tous les jours", :fr) == "FREQ=DAILY;COUNT=5"
      assert rule("toutes les semaines", :fr) == "FREQ=WEEKLY;COUNT=5"
      assert rule("tous les mois", :fr) == "FREQ=MONTHLY;COUNT=5"
      assert rule("tous les ans", :fr) == "FREQ=YEARLY;COUNT=5"
      assert rule("tous les trimestres", :fr) == "FREQ=MONTHLY;INTERVAL=3;COUNT=5"
    end

    test "and Spanish does the same" do
      assert rule("todos los días", :es) == "FREQ=DAILY;COUNT=5"
      assert rule("todas las semanas", :es) == "FREQ=WEEKLY;COUNT=5"
      assert rule("todos los meses", :es) == "FREQ=MONTHLY;COUNT=5"
      assert rule("todos los años", :es) == "FREQ=YEARLY;COUNT=5"
    end

    # A count still stands between the marker and the period, which puts it
    # one word further back than the single-word locales need.
    test "a count may still follow the pair" do
      assert rule("tous les deux mois", :fr) == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
      assert rule("chaque second mois", :fr) == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
      assert rule("toutes les deux semaines", :fr) == "FREQ=WEEKLY;INTERVAL=2;COUNT=5"
      assert rule("tous les 2 mois", :fr) == "FREQ=MONTHLY;INTERVAL=2;COUNT=5"
    end

    # The bare words stay markers in their own right, because a weekday is
    # named wherever in the line it falls and needs no adjacency.
    test "the bare word still marks a weekday phrase" do
      assert rule("tous les lundis", :fr) == "FREQ=WEEKLY;BYDAY=MO;COUNT=5"
      assert rule("todos los lunes", :es) == "FREQ=WEEKLY;BYDAY=MO;COUNT=5"
    end
  end

  describe "a name is read as it is written" do
    # No locale writes a weekday or a month with an ordinal suffix, and the
    # only words that carry one are digits, which are no names either — so
    # trimming one before a name lookup could never help and only ever
    # invented a match. The phrases above are the guard that removing it cost
    # nothing; these two are the bare ordinal-and-weekday forms, which had no
    # test of their own.
    test "a bare ordinal beside a weekday still reads as one" do
      assert rule("1st Monday") == "FREQ=MONTHLY;BYDAY=1MO;COUNT=5"
      assert rule("3rd Wednesday") == "FREQ=MONTHLY;BYDAY=3WE;COUNT=5"
    end
  end

  describe "rendering a set of dates" do
    test "the margin gets the dates and a count when there are more" do
      formatted = Sheet.new("every Monday", locale: :en).lines |> hd() |> Map.fetch!(:formatted)

      # The count leads, because a margin truncates from the right and "how
      # many" is the part worth keeping when the list is cut short.
      assert formatted =~ "5 dates"
      assert formatted =~ "…"
    end

    test "a set that fits is listed without a count" do
      formatted =
        Sheet.new("every Friday the 13th in 2027", locale: :en).lines
        |> hd()
        |> Map.fetch!(:formatted)

      assert formatted == "Aug 13, 2027"
    end
  end

  describe "a Japanese phrase written without spaces" do
    # Japanese writes an ordinal joined to its number (`第4`) and a month as a
    # number joined to its counter (`11月`), and the segmenter hands each over
    # in two pieces. Both are put back together by reading adjacent words as
    # one, so the lookups still go to the lexicon and to CLDR.
    test "an ordinal and a weekday within a named month" do
      # Thanksgiving, in Japanese. The same rule the English phrase compiles to.
      assert rule("11月の第4木曜日", :ja) ==
               "FREQ=YEARLY;BYMONTH=11;BYDAY=4TH;COUNT=5"

      assert rule("4th Thursday of November") == "FREQ=YEARLY;BYMONTH=11;BYDAY=4TH;COUNT=5"
    end

    test "an ordinal and a weekday with no month" do
      assert rule("第1月曜日", :ja) == "FREQ=MONTHLY;BYDAY=1MO;COUNT=5"

      assert rule("毎月第2火曜日", :ja) ==
               "FREQ=MONTHLY;BYDAY=2TU;COUNT=5"
    end

    # CLDR abbreviates Monday to `月`, which is also the counter in `11月`. A
    # month that has been read must therefore spend its words, or the weekday
    # search finds Monday inside November, puts the weekday before the ordinal
    # and answers with the 4th of every month.
    test "the month counter is not mistaken for Monday" do
      thanksgiving = rule("11月の第4木曜日", :ja)

      assert thanksgiving =~ "BYDAY=4TH"
      # Not `=~ "MO"`, which `BYMONTH` satisfies on its own.
      refute thanksgiving =~ "BYDAY=4MO"
      refute thanksgiving =~ "BYMONTHDAY"
    end

    test "a weekday is still read when the month ends in the same character" do
      # `6月` spends the counter, so the `月` beginning `月曜日` is still Monday.
      assert rule("6月の毎週月曜日", :ja) ==
               "FREQ=YEARLY;BYMONTH=6;BYDAY=MO;COUNT=5"
    end
  end

  describe "recurrence phrases in every lexicon locale" do
    defp weekdays(source, locale) do
      source
      |> dates(locale: locale)
      |> Enum.map(&Date.day_of_week/1)
      |> Enum.uniq()
    end

    test "`every Monday` is recognised in each locale's own words" do
      # The day names come from CLDR, so the only thing authored per locale is
      # the word that marks the phrase as recurring.
      assert weekdays("every Monday", :en) == [1]
      assert weekdays("jeden Montag", :de) == [1]
      assert weekdays("chaque lundi", :fr) == [1]
      assert weekdays("cada lunes", :es) == [1]
      assert weekdays("毎週月曜日", :ja) == [1]
    end

    test "a plural weekday works where the language uses one" do
      # `tous les lundis` is how a French speaker says it, and CLDR holds only
      # `lundi`.
      assert weekdays("tous les lundis", :fr) == [1]
      assert weekdays("every Mondays", :en) == [1]
    end

    test "spelled ordinals are recognised in each locale, inflections included" do
      # `letzten`, `dernière` and `última` are the same position in three
      # languages, and each is written several ways depending on what it
      # agrees with.
      for {source, locale} <- [
            {"last Friday of the month", :en},
            {"jeden letzten Freitag", :de},
            {"dernier vendredi du mois", :fr},
            {"último viernes del mes", :es}
          ] do
        assert weekdays(source, locale) == [5], "#{source} in #{locale}"
      end
    end

    test "an ordinal positions the occurrence, not just the day" do
      # `第二火曜日` is the *second* Tuesday, so consecutive dates are a month
      # apart rather than a week.
      assert [first, second | _rest] = dates("毎月第二火曜日", locale: :ja)

      assert Date.day_of_week(first) == 2
      assert Date.diff(second, first) > 21
    end

    test "one locale's vocabulary is not another's" do
      # The lexicons do not pool. `jeden` is not an English word and reading it
      # as one would make an English sheet quietly accept German.
      assert Sheet.new("jeden Montag", locale: :en).lines |> hd() |> Map.get(:value) == nil
      assert Sheet.new("every Monday", locale: :de).lines |> hd() |> Map.get(:value) == nil
    end

    test "a regional tag reads its language's lexicon" do
      # `de-AT` has no lexicon of its own and must not fall all the way back to
      # English.
      assert weekdays("jeden Montag", :"de-AT") == [1]
    end
  end

  describe "several weekdays" do
    test "are read whole, however they are joined" do
      for source <- [
            "every Monday, Wednesday and Friday",
            "every Monday, Wednesday, and Friday",
            "every Mon, Wed, Fri",
            "every Mon/Wed/Fri",
            "every Mon Wed Fri",
            "every Monday & Wednesday & Friday",
            "every Friday, Monday or Wednesday",
            "every Monday and every Wednesday and every Friday"
          ] do
        assert rule(source) == "FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=5", source
      end
    end

    test "in every locale's own words" do
      for {source, locale} <- [
            {"every Mon and Wed", :"en-GB"},
            {"jeden Mo. und Mi.", :de},
            {"tous les lundis et les mercredis", :fr},
            {"cada lunes y miércoles", :es},
            {"毎週月曜日と水曜日", :ja},
            {"毎週月・水", :ja},
            {"毎週月水", :ja}
          ] do
        assert rule(source, locale) == "FREQ=WEEKLY;BYDAY=MO,WE;COUNT=5", source
      end
    end

    test "may run from one to another" do
      for {source, locale} <- [
            {"every Monday to Friday", :en},
            {"every Monday through Friday", :en},
            {"every Mon-Fri", :en},
            {"every Mon – Fri", :en},
            {"jeden Montag bis Freitag", :de},
            {"chaque lundi à vendredi", :fr},
            {"cada lunes a viernes", :es},
            {"毎週月曜日から金曜日", :ja},
            {"毎週月〜金", :ja}
          ] do
        assert rule(source, locale) == "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;COUNT=5", source
      end

      assert rule("every Saturday to Monday") == "FREQ=WEEKLY;BYDAY=MO,SA,SU;COUNT=5"
    end

    test "keep to a month, and take a position each" do
      assert rule("every Monday and Wednesday in June") ==
               "FREQ=YEARLY;BYMONTH=6;BYDAY=MO,WE;COUNT=5"

      assert rule("first Monday and Friday of the month") ==
               "FREQ=MONTHLY;BYDAY=1MO,1FR;COUNT=5"

      assert dates("last Monday and Friday of June 2027") == [~D[2027-06-25], ~D[2027-06-28]]
    end

    test "end at the first word that does not join them" do
      for source <- ["every Monday call Sun Microsystems", "every Monday, buy milk by Friday"] do
        assert rule(source) == "FREQ=WEEKLY;BYDAY=MO;COUNT=5", source
      end
    end

    # It may mean every Monday as well as the Fridays, which no one rule says.
    test "are refused beside a day of the month" do
      assert matched("every Monday and Friday the 13th") == :error
      assert rule("every Friday the 13th") == "FREQ=MONTHLY;BYMONTHDAY=13;BYDAY=FR;COUNT=5"
    end
  end

  describe "a month with `de` elided onto it" do
    test "is read, with either apostrophe and with or without the accent" do
      for source <- ["d'août", "d’août", "D'AOÛT", "d'aout"] do
        assert rule("chaque lundi " <> source, :fr) == "FREQ=YEARLY;BYMONTH=8;BYDAY=MO;COUNT=5"
      end
    end

    test "with a year" do
      assert dates("dernier vendredi d'avril 2027", locale: :fr) == [~D[2027-04-30]]
    end
  end

  describe "a month beside days that are not named" do
    test "keeps every day and every working day to it" do
      assert rule("every day in June") == "FREQ=DAILY;BYMONTH=6;COUNT=5"
      assert rule("tous les jours d'août", :fr) == "FREQ=DAILY;BYMONTH=8;COUNT=5"

      assert rule("every weekday in June") ==
               "FREQ=YEARLY;BYMONTH=6;BYDAY=MO,TU,WE,TH,FR;COUNT=5"

      assert rule("last weekday of June") ==
               "FREQ=YEARLY;BYMONTH=6;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=5"
    end

    test "but a month the line runs up to is not one it keeps to" do
      assert rule("every Monday until June") == "FREQ=WEEKLY;BYDAY=MO;COUNT=5"
      assert rule("every workday until June") == "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;COUNT=5"
      assert rule("jeden Montag bis Juni", :de) == "FREQ=WEEKLY;BYDAY=MO;COUNT=5"
    end
  end

  describe "days left out" do
    test "are taken from every day, in every locale's own words" do
      for {source, locale} <- [
            {"every day except Sunday", :en},
            {"every day but Sunday", :"en-GB"},
            {"every day except on Sundays", :en},
            {"every day other than Sunday", :en},
            {"jeden Tag außer Sonntag", :de},
            {"jeden Tag bis auf Sonntag", :de},
            {"tous les jours sauf le dimanche", :fr},
            {"tous les jours à l’exception du dimanche", :fr},
            {"todos los días excepto el domingo", :es},
            {"日曜日以外の毎日", :ja},
            {"毎日(日曜日を除く)", :ja}
          ] do
        assert rule(source, locale) == "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR,SA;COUNT=5", source
      end
    end

    test "from the working week, and from days that are named" do
      for source <- [
            "every weekday except Wednesday",
            "every Monday to Friday except Wednesday",
            "every day except Wednesday, Saturday and Sunday"
          ] do
        assert rule(source) == "FREQ=WEEKLY;BYDAY=MO,TU,TH,FR;COUNT=5", source
      end
    end

    test "and the month is still kept to" do
      expected = "FREQ=YEARLY;BYMONTH=6;BYDAY=MO,TU,WE,TH,FR,SA;COUNT=5"

      assert rule("every day except Sunday in June") == expected
      assert rule("every day in June except Sundays") == expected
    end

    test "but anything else left out is refused rather than ignored" do
      for source <- [
            "every day except weekends",
            "every day except June",
            "every Monday except in June",
            "every Monday except the first",
            "every day except Friday the 13th",
            "every weekday except Friday the 13th",
            "every Monday except Monday",
            "every other day except Sunday"
          ] do
        assert matched(source) == :error, source
      end
    end

    test "and a `but` that leaves no day out is prose" do
      assert rule("every Monday but I am busy") == "FREQ=WEEKLY;BYDAY=MO;COUNT=5"
    end
  end

  describe "weekdays spaced apart" do
    test "are read with the count before the day or before the week" do
      for {source, locale} <- [
            {"every other Monday", :en},
            {"every alternate Monday", :"en-GB"},
            {"every two Mondays", :en},
            {"every 2 weeks on Monday", :en},
            {"every second week on Monday", :en},
            {"every 2nd week on Monday", :en},
            {"Mondays every other week", :en},
            {"alle zwei Wochen am Montag", :de},
            {"jede zweite Woche am Montag", :de},
            {"toutes les deux semaines le lundi", :fr},
            {"cada dos lunes", :es},
            {"隔週月曜日", :ja}
          ] do
        assert rule(source, locale) == "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO;COUNT=5", source
      end
    end

    # An interval counts from the week the rule starts in, so asked on a
    # Saturday it would pass over the Monday two days on.
    test "are counted from the first to come" do
      saturday = ~U[2026-12-26 09:00:00Z]

      assert [~D[2026-12-28], ~D[2027-01-11] | _rest] =
               dates("every other Monday", reference_datetime: saturday)

      assert [~D[2026-12-28], ~D[2027-01-01], ~D[2027-01-11] | _rest] =
               dates("every other Monday and Friday", reference_datetime: saturday)

      assert [~D[2027-01-04], ~D[2027-03-01] | _rest] =
               dates("first Monday of every other month", reference_datetime: saturday)
    end

    test "and a position keeps to the period it is in" do
      assert rule("first Monday of every quarter") ==
               "FREQ=MONTHLY;BYMONTH=1,4,7,10;BYDAY=1MO;COUNT=5"

      assert rule("last weekday of every quarter") ==
               "FREQ=MONTHLY;BYMONTH=3,6,9,12;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=5"

      assert rule("first Monday of every year") == "FREQ=YEARLY;BYDAY=1MO;COUNT=5"
    end

    test "and `second` is every other one, in every locale's own words" do
      for {source, locale} <- [
            {"every second Monday", :en},
            {"every 2nd Monday", :en},
            {"every 2nd Monday", :"en-GB"},
            {"every second Monday until June", :en},
            {"jeden zweiten Montag", :de},
            {"jeder zweite Montag", :de},
            {"chaque deuxième lundi", :fr},
            {"chaque second lundi", :fr},
            {"tous les deuxièmes lundis", :fr},
            {"cada segundo lunes", :es}
          ] do
        assert rule(source, locale) == "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO;COUNT=5", source
      end
    end

    test "unless the line names a month for it to be second in" do
      for {source, locale} <- [
            {"every second Monday of the month", :en},
            {"every 2nd Monday of the month", :en},
            {"every month on the second Monday", :en},
            {"second Monday", :en},
            {"jeden zweiten Montag im Monat", :de},
            {"tous les deuxièmes lundis du mois", :fr},
            {"cada segundo lunes del mes", :es},
            {"毎月第2月曜日", :ja},
            {"毎月第二月曜日", :ja}
          ] do
        assert rule(source, locale) == "FREQ=MONTHLY;BYDAY=2MO;COUNT=5", source
      end

      assert rule("every second Monday in June") == "FREQ=YEARLY;BYMONTH=6;BYDAY=2MO;COUNT=5"
    end

    test "and any other position is one in the month" do
      assert rule("every first Monday") == "FREQ=MONTHLY;BYDAY=1MO;COUNT=5"
      assert rule("every third Monday") == "FREQ=MONTHLY;BYDAY=3MO;COUNT=5"
      assert rule("every last Monday") == "FREQ=MONTHLY;BYDAY=-1MO;COUNT=5"
    end

    test "and what no one rule says is refused" do
      for source <- [
            "every other workday",
            "every 2 working days",
            "every second workday",
            "every other Friday the 13th",
            "every Monday and every other Friday"
          ] do
        assert matched(source) == :error, source
      end
    end
  end

  test "a Japanese joining word is parted from the day the dictionary gives it" do
    assert rule("毎週月曜日と金曜日", :ja) == "FREQ=WEEKLY;BYDAY=MO,FR;COUNT=5"
  end

  test "a day or a month is found without its accent" do
    for {with_accent, without, locale} <- [
          {"cada miércoles", "cada miercoles", :es},
          {"chaque jeudi de août", "chaque jeudi de aout", :fr}
        ] do
      [expected, answer] = Sheet.new(with_accent <> "\n" <> without, locale: locale).lines

      assert is_binary(answer.formatted)
      assert answer.formatted == expected.formatted
    end
  end
end
