defmodule LocalizePad.Temporal.Recurrence do
  @moduledoc """
  Recurring dates: `every Friday the 13th`, `4th Thursday of November`,
  `last weekday of every month`, `every 2 weeks`.

  ## Why this is worth having

  Soulver has no recurrence at all, and it is the clearest case of a question
  people genuinely ask that a notepad calculator has never answered. "When is
  the next Friday the 13th" is a lookup in a calendar app and a one-liner here.

  ## Phrases in, RRULE out

  Every phrase compiles to an RFC 5545 rule string and is handed to
  `Tempo.RRule.parse!/2`. Nothing about recurrence is implemented here — the
  whole job is turning English into a rule the library already understands,
  which is why the module is mostly tables.

  ## A period repeats only when the line says so

  `every month` repeats monthly and `last month` is prose, and the only
  difference between them is the marker: a period is an ordinary noun, so
  naming one is not asking for a series of them. The period itself is CLDR's
  unit identifier rather than a word written here, which is what makes
  `jeden Monat`, `chaque mois` and `cada mes` work without a list of periods
  per locale; see `@frequencies`.

  Between the marker and the period may stand a count, and nothing else:
  `every other week`, `every second week`, `every 2 weeks` and `alle zwei
  Wochen` all space the occurrences two apart. The word saying so is read by
  `LocalizePad.Lexicon.interval/2`, and all but one of its forms come from
  CLDR too — the locale's spelling of the number and of the position, with
  German's cases and Spanish's genders included. Only an idiom with no
  number in it has to be authored, which in these five locales is English's
  `other` alone.

  A word the lexicon cannot read stops the line rather than being stepped
  over, so `every single day` is prose. The marker itself may be two words,
  which is how `tous les mois` and `todos los meses` are read without
  stepping over anything: `tous` and `todos` mean "every" only with the
  definite article behind them, so the pair is one marker and the lexicon
  holds it as one.

  A line naming the weekdays is none of these, whatever period stands in it.
  `chaque jour ouvrable` is every *working* day, so it is prose here rather
  than the five consecutive dates the plain `day` beside the marker would
  otherwise have given.

  ## Weekday and month names come from CLDR

  The names are read from `Localize.Calendar`, so `every Monday`, `jeden
  Montag`, `chaque lundi`, `cada lunes` and `毎週月曜日` all find their day the
  same way, with no list of day names written here.

  Three things CLDR has no table for are authored per locale in
  `LocalizePad.Lexicon`: the word marking a phrase as recurring, the spelled
  ordinals that position an occurrence, and the word for a working day.

  `LocalizePad.Almanac.Weekdays` and `LocalizePad.Almanac.Months` hold the
  names, and read each with an `s` as well, since `tous les lundis` is how a
  French speaker says "every Monday" and CLDR holds only `lundi`. That is the
  heuristic that went badly wrong when it was tried on units, and the
  difference is scope: there it retried every unresolved word against thousands
  of aliases, and here only a line already known to be a recurrence asks.

  Several weekdays are read together, as a list or a span: `every Monday and
  Wednesday`, `jeden Montag bis Freitag`, `毎週月水金`.

  Weekdays may be left out, `every day except Sunday`, and spaced apart, `every
  other Monday` or `every 2 weeks on Monday`, counted from the first one to
  come. `every second Monday` is every other one too, unless the line names a
  month or a longer period for it to be second in. What no one rule can say is refused: `every other working day`, or
  `every Monday except the first`.

  ## Japanese needs no spaces

  `毎週月曜日` is one run of characters that the tokenizer segments into 毎週
  and 月曜日 using the locale's own vocabulary, at which point the marker and
  the day name are ordinary tokens and everything above applies unchanged.

  ## Answers are sets

  A recurrence has no single answer, so this returns a `Tempo.IntervalSet`.
  The count is bounded because most rules are infinite; see `@default_count`.

  """

  alias LocalizePad.Almanac.Months
  alias LocalizePad.{Lexicon, Token}
  alias LocalizePad.Temporal.Recurrence.{Excluded, WeekdayList}

  # Enough occurrences to answer "when is the next one" and see the pattern,
  # few enough to render in a margin. A stated year bounds it instead.
  @default_count 5

  @weekday_codes %{1 => "MO", 2 => "TU", 3 => "WE", 4 => "TH", 5 => "FR", 6 => "SA", 7 => "SU"}

  # Monday to Friday. The working week is the reader's territory's business in
  # `LocalizePad.Temporal.Workdays`, which asks CLDR; a recurrence rule has to
  # name the days in the rule itself, and RFC 5545 has nowhere to say "the
  # working week" instead.
  @working_week [1, 2, 3, 4, 5]

  # An ordinal written in digits — `4th`, `13th`. No locale spells these, and
  # the tokenizer no longer hands them over on their own: Calendrical 2 reads
  # `4th Thursday` as one date expression, so the ordinal and the weekday
  # arrive inside a single token's source rather than as two tokens.
  @written_ordinal ~r/^(\d+)(?:st|nd|rd|th)$/u

  # How often a period of time comes round, as RFC 5545 writes it.
  #
  # The key is CLDR's unit identifier, so the word a reader types is whatever
  # names that unit in their locale — `every month`, `jeden Monat`, `chaque
  # mois`, `cada mes` — and no period vocabulary is written here. A quarter,
  # a decade and a century have no frequency of their own in RFC 5545 and are
  # a longer interval of one that does. The quarter keeps its name until the
  # rule is written, since its first Monday is not that of any third month.
  #
  # Nothing shorter than a day: a recurrence here answers with dates, and the
  # phrase is counted from a date with no time of day in it, so `every hour`
  # has nothing to count from and still reads as prose.
  @frequencies %{
    "day" => {"DAILY", 1},
    "week" => {"WEEKLY", 1},
    "month" => {"MONTHLY", 1},
    "year" => {"YEARLY", 1},
    "quarter" => {"QUARTERLY", 1},
    "decade" => {"YEARLY", 10},
    "century" => {"YEARLY", 100}
  }

  # The periods that hold more than one of each weekday, which are the ones a
  # weekday can be the second of.
  @holding_periods ["month", "quarter", "year", "decade", "century"]

  @doc """
  Recognises a recurrence phrase.

  ### Arguments

  * `tokens` - the tokens for one line.

  * `options` - a keyword list of options.

  ### Options

  * `:locale` - the locale whose weekday and month names apply. Defaults to
    `Localize.get_locale/0`.

  ### Returns

  * `{:ok, {:recurrence, rule, from}}` where `rule` is an RFC 5545 rule string
    and `from` is the date to start searching at.

  * `:error` when the line is not a recurrence.

  ### Examples

      iex> {:ok, tokens} =
      ...>   LocalizePad.Tokenizer.tokenize("every Friday the 13th", locale: :en)
      iex> {:ok, {:recurrence, rule, _from}} =
      ...>   LocalizePad.Temporal.Recurrence.match(tokens, locale: :en)
      iex> rule
      "FREQ=MONTHLY;BYMONTHDAY=13;BYDAY=FR;COUNT=5"

  """
  @spec match([Token.t()], keyword()) :: {:ok, {:recurrence, String.t(), Date.t()}} | :error
  def match(tokens, options \\ []) when is_list(tokens) do
    locale = Keyword.get_lazy(options, :locale, &Localize.get_locale/0)
    words = words(tokens, lexicon_locale(locale))

    if recurring?(words, tokens, lexicon_locale(locale)) do
      build(tokens, locale, options)
    else
      :error
    end
  end

  # The words of the line, taken from inside each token rather than one per
  # token. A token may hold several — `4th Thursday` is one temporal token —
  # and the ordinal and the weekday in it are what mark the line as recurring.
  #
  # An elided "of" is dropped from the front of its word: `d'août` is `août`.
  defp words(tokens, locale) do
    Enum.flat_map(tokens, fn token ->
      token.source
      |> String.downcase()
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.map(&unelided(&1, locale))
    end)
  end

  defp unelided(word, locale) do
    {_elided, rest} = Lexicon.split_elision(word, locale)

    rest
  end

  # Japanese joins an ordinal to its number (`第4`) and a month number to its
  # counter (`11月`), and the segmenter hands both over in two pieces. Reading
  # each adjacent pair as one word puts them back together, so the lookups
  # still go to the lexicon and to CLDR — `第4` is already a lexicon ordinal
  # and `11月` is CLDR's own name for November — rather than to a table of
  # Japanese written here. The index reported is the first part's, which is
  # what positions the ordinal against the weekday.
  defp joined_words(words) do
    words
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.with_index()
    |> Enum.map(fn {[first, second], index} -> {first <> second, index} end)
  end

  # `every` marks a recurrence outright; an ordinal-plus-weekday phrase is one
  # even without it, as in `4th Thursday of November`. Both words come from the
  # locale's lexicon, so `jeden Montag` is recognised the same way.
  defp recurring?(words, tokens, locale) do
    Enum.any?(words, &Lexicon.every?(&1, locale)) or
      spelled_ordinal?(words, locale) or
      Enum.any?(words, &written_ordinal/1) or
      Enum.any?(tokens, &(&1.kind == :ordinal))
  end

  defp spelled_ordinal?(words, locale) do
    not is_nil(spelled_ordinal(words, locale) || joined_ordinal(words, locale))
  end

  defp written_ordinal(word) do
    case Regex.run(@written_ordinal, word) do
      [_whole, digits] -> String.to_integer(digits)
      nil -> nil
    end
  end

  defp build(tokens, locale, options) do
    lexicon = lexicon_locale(locale)
    tokens = Enum.flat_map(tokens, &part_ordinal/1)
    {spacing, spent} = find_spacing(tokens, locale, lexicon)

    with {:ok, facts} <- facts(spend(tokens, spent), spacing, locale, lexicon),
         {:ok, {frequency, parts}} <- compose(facts),
         {:ok, frequency, interval} <- space(frequency, facts) do
      from = start_date(tokens, options)
      rule = bound(write(frequency, interval, parts), tokens)

      {:ok, {:recurrence, rule, anchor(from, frequency, interval, parts)}}
    end
  end

  # The date scanner reads `2nd Monday` as one token in some locales and as two
  # in others. It is two here, so that the position can be read, and spent,
  # apart from the day.
  defp part_ordinal(%Token{kind: :temporal, source: source} = token) do
    case String.split(source, ~r/\s+/u, parts: 2) do
      [first, rest] -> part_ordinal(token, written_ordinal(first), first, rest)
      _one_word -> [token]
    end
  end

  defp part_ordinal(token) do
    [token]
  end

  defp part_ordinal(token, nil, _first, _rest) do
    [token]
  end

  defp part_ordinal(token, position, first, rest) do
    [Token.new(:ordinal, position, first), %{token | source: rest}]
  end

  # The word that says how far apart the occurrences fall is spent on that:
  # `every second week on Friday` is no second Friday.
  defp spend(tokens, nil) do
    tokens
  end

  defp spend(tokens, index) do
    List.update_at(tokens, index, &%{&1 | kind: :word, value: "", source: ""})
  end

  defp facts(tokens, spacing, locale, lexicon) do
    words = tokens |> words(lexicon) |> WeekdayList.split(locale)

    with {:ok, words, excluded, exception_position} <- Excluded.split(words, locale, lexicon) do
      {month, month_words} = find_month(words, tokens, locale)

      # A Japanese month is a number and its counter — `11月` — and CLDR's
      # abbreviation for Monday is that same counter on its own. Once the pair
      # has been read as November its words are spent, so they are blanked
      # before the weekday is looked for. Left in, `11月の第4木曜日` found
      # Monday inside November, which put the weekday before the ordinal and
      # answered with the 4th of every month instead of the 4th Thursday.
      remaining = blank(words, month_words)

      {ordinal, ordinal_position} = find_ordinal(remaining, tokens, lexicon)
      {days, weekday_position} = WeekdayList.find(remaining, locale, lexicon)

      without(
        %{
          days: days,
          month: kept_to(month, month_words, words, lexicon),
          ordinal: ordinal,
          # Whether the ordinal names a position or a day of the month comes
          # down to where it sits. `4th Thursday` puts it before the weekday
          # and means the fourth one; `Friday the 13th` puts it after and means
          # the 13th day.
          trailing?: !!(ordinal && weekday_position && ordinal_position > weekday_position),
          working: working(remaining, lexicon),
          coarser_period?: coarser_period?(tokens),
          names_a_month?: Enum.any?(tokens, &(&1.kind == :unit and &1.value == "month")),
          spacing: spacing
        },
        excluded,
        # `every Monday except Friday the 13th` leaves out one date and not a
        # weekday, which no rule here says.
        !!(ordinal && exception_position && ordinal_position > exception_position)
      )
    end
  end

  defp working(words, lexicon) do
    if Enum.any?(words, &Lexicon.weekday?(&1, lexicon)) do
      @working_week
    else
      []
    end
  end

  # The facts with the days left out taken from the days the line is about,
  # whichever way it says which those are.
  defp without(facts, [], _dated?) do
    {:ok, facts}
  end

  defp without(_facts, _excluded, true) do
    :error
  end

  defp without(%{days: [_ | _] = days} = facts, excluded, _dated?) do
    left(%{facts | days: days -- excluded}, :days)
  end

  defp without(%{working: [_ | _] = working} = facts, excluded, _dated?) do
    left(%{facts | working: working -- excluded}, :working)
  end

  defp without(%{spacing: {"DAILY", 1}, ordinal: nil} = facts, excluded, _dated?) do
    left(%{facts | days: Enum.to_list(1..7) -- excluded, spacing: nil}, :days)
  end

  defp without(_facts, _excluded, _dated?) do
    :error
  end

  defp left(facts, kind) do
    if Enum.empty?(Map.fetch!(facts, kind)) do
      :error
    else
      {:ok, facts}
    end
  end

  # The month the line keeps to, which is not one it runs up to: `every Monday
  # until June` names June and has no Monday in it.
  defp kept_to(month, [index | _rest], words, locale) when index > 0 do
    if Lexicon.link(Enum.at(words, index - 1), locale) == {:ok, :span} do
      nil
    else
      month
    end
  end

  defp kept_to(month, _month_words, _words, _locale) do
    month
  end

  # Replaces the words at `indices` with an empty string, which matches no name
  # and no lexicon entry, so later lookups skip them while every other word
  # keeps the position the ordinal and the weekday are compared by.
  defp blank(words, indices) do
    spent = MapSet.new(indices)

    Enum.with_index(words, fn word, index ->
      if MapSet.member?(spent, index) do
        ""
      else
        word
      end
    end)
  end

  # `every Friday the 13th` — day 13 of each month, kept only when it is a
  # Friday. `BYDAY` filters rather than selects once `BYMONTHDAY` is present.
  defp compose(%{days: [weekday], ordinal: day, trailing?: true}) when is_integer(day) do
    {:ok, {"MONTHLY", "BYMONTHDAY=#{day};BYDAY=#{by_day([weekday])}"}}
  end

  # `every Monday and Friday the 13th` may mean every Monday as well, which no
  # one rule says, so it is refused rather than answered with half of it.
  defp compose(%{days: [_, _ | _], ordinal: day, trailing?: true}) when is_integer(day) do
    :error
  end

  # An ordinal that picks a weekday out of a month runs from the first to the
  # fifth, or backwards from the last to the fifth-last. No month holds a
  # sixth Monday, let alone a twenty-first — but RFC 5545 takes the number
  # without complaint and answers with no dates at all, so `21st Monday` and
  # `6th Thursday of November` showed the reader an empty answer and said
  # nothing about why.
  #
  # This stands as a clause of its own rather than a guard on the two below,
  # because a guard that merely failed would fall through to the clauses that
  # read no ordinal: `21st Monday` would have answered with every Monday and
  # `21st Thursday of November` with every Thursday in November, which is a
  # confident wrong answer in place of a blank one.
  #
  # It comes after the clause above, where the ordinal is a day of the month
  # rather than a position — `every Friday the 13th` is a thirteenth, and
  # `every Friday the 31st` a thirty-first.
  defp compose(%{days: [_ | _], ordinal: ordinal})
       when is_integer(ordinal) and not (ordinal in -5..-1 or ordinal in 1..5) do
    :error
  end

  # `4th Thursday of November` — Thanksgiving, as a rule.
  defp compose(%{days: [_ | _] = days, month: month, ordinal: ordinal})
       when not is_nil(month) and is_integer(ordinal) do
    {:ok, {"YEARLY", "BYMONTH=#{month};BYDAY=#{by_day(days, ordinal)}"}}
  end

  # `last working day of June` — the working days of June, then the last.
  defp compose(%{ordinal: ordinal, month: month, working: [_ | _] = working})
       when is_integer(ordinal) and not is_nil(month) do
    {:ok, {"YEARLY", "BYMONTH=#{month};BYDAY=#{by_day(working)};BYSETPOS=#{ordinal}"}}
  end

  # The first Monday of a quarter is in its first month, and the last in its
  # last.
  defp compose(%{spacing: {"QUARTERLY", 1}, ordinal: ordinal, trailing?: false} = facts)
       when is_integer(ordinal) do
    months =
      if ordinal > 0 do
        "1,4,7,10"
      else
        "3,6,9,12"
      end

    with {:ok, {frequency, parts}} <- compose(%{facts | spacing: nil}) do
      {:ok, {frequency, "BYMONTH=#{months};#{parts}"}}
    end
  end

  # `last weekday of every month` — every weekday expanded, then the last.
  defp compose(%{ordinal: ordinal, working: [_ | _] = working}) when is_integer(ordinal) do
    {:ok, {"MONTHLY", "BYDAY=#{by_day(working)};BYSETPOS=#{ordinal}"}}
  end

  # `first Monday and Friday of the month` is the first of each.
  defp compose(%{days: [_ | _] = days, ordinal: ordinal}) when is_integer(ordinal) do
    {:ok, {"MONTHLY", "BYDAY=#{by_day(days, ordinal)}"}}
  end

  # `every Monday in June` — every Monday, but only in that month. Without
  # this the month was read and then dropped: the phrase fell through to the
  # weekly rule below and answered with the next five Mondays from today,
  # which is a plausible-looking answer to a question nobody asked.
  defp compose(%{days: [_ | _] = days, month: month}) when not is_nil(month) do
    {:ok, {"YEARLY", "BYMONTH=#{month};BYDAY=#{by_day(days)}"}}
  end

  defp compose(%{days: [_ | _] = days}) do
    {:ok, {"WEEKLY", "BYDAY=#{by_day(days)}"}}
  end

  # `every workday` — the working week, Monday to Friday. Two phrasings reach
  # here and both want this rule: a word that names the working days on its
  # own (`every workday`, `jeden Werktag`, `毎平日`), and one qualifying a
  # period (`chaque jour ouvrable`, `cada día laborable`, `todos los días
  # laborables`), where the period reader sees only the `day` beside the
  # marker and would otherwise answer with five consecutive dates, the
  # weekend among them.
  #
  # Which is why these stand before the period clauses rather than after them,
  # and why they need no marker of their own in the facts: a line reaches
  # `compose/1` only once `recurring?/3` has found an `every` marker or an
  # ordinal, and every ordinal paired with these words was spent on
  # `BYSETPOS` above — `last weekday of every month` is the last of them
  # rather than all of them. So a bare `workdays`, with neither, never
  # arrives, and is still the count it always was.
  #
  # The line may name no period but a day, because these words qualify a day
  # and nothing else. `every working month` and `every business month` are
  # prose, and read without this they answered with the working week.
  #
  # It is the period the line names anywhere that decides, not the one beside
  # the marker: `every working month` has nothing beside the marker, since
  # `working` stands between it and the month, so `period` is nil there just
  # as it is for `every workday`. And it cannot be adjacency to the weekday
  # word either, because French and Spanish put the qualifier behind the noun
  # — `jour ouvrable`, `día laborable` — where English puts it in front.
  defp compose(%{working: [_ | _] = working, coarser_period?: false, month: month})
       when not is_nil(month) do
    {:ok, {"YEARLY", "BYMONTH=#{month};BYDAY=#{by_day(working)}"}}
  end

  defp compose(%{working: [_ | _] = working, coarser_period?: false}) do
    {:ok, {"WEEKLY", "BYDAY=#{by_day(working)}"}}
  end

  # `every month` — a period with nothing else said about it repeats on its
  # own terms, from the day the question is asked on. Last in the group, so a
  # phrase that also names a weekday or a position keeps the richer reading:
  # `last weekday of every month` names a month here too, and is the last
  # weekday of it rather than simply monthly.
  #
  # A day may be kept to a month, as `every day in June` is.
  defp compose(%{spacing: {"DAILY", _interval}, month: month, working: []})
       when not is_nil(month) do
    {:ok, {"DAILY", "BYMONTH=#{month}"}}
  end

  defp compose(%{spacing: {frequency, _interval}, working: []}) do
    {:ok, {frequency, ""}}
  end

  defp compose(_facts) do
    :error
  end

  # How often the rule comes round, from how often its days do and how far
  # apart the line says they fall. The two have to be of a kind: a rule cannot
  # say every other working day, so that is refused rather than answered with
  # each of them.
  defp space(frequency, %{spacing: nil}) do
    {:ok, frequency, 1}
  end

  defp space(frequency, %{spacing: {frequency, interval}}) do
    {:ok, frequency, interval}
  end

  # `first Monday of every year` is one in the year and not one in each month,
  # unless the line names the month as well.
  defp space("MONTHLY", %{
         spacing: {"YEARLY", interval},
         ordinal: ordinal,
         trailing?: false,
         names_a_month?: false
       })
       when is_integer(ordinal) do
    {:ok, "YEARLY", interval}
  end

  # `every other Monday in June` counts weeks and keeps to the month.
  defp space("YEARLY", %{spacing: {"WEEKLY", interval}, ordinal: nil}) when interval > 1 do
    {:ok, "WEEKLY", interval}
  end

  # Composed with the months of the quarter in it, which is all it needs.
  defp space("MONTHLY", %{spacing: {"QUARTERLY", 1}, ordinal: ordinal, trailing?: false})
       when is_integer(ordinal) do
    {:ok, "MONTHLY", 1}
  end

  defp space(_frequency, %{spacing: {"QUARTERLY", _interval}}) do
    :error
  end

  defp space(frequency, %{spacing: {_period, 1}}) do
    {:ok, frequency, 1}
  end

  defp space(_frequency, _facts) do
    :error
  end

  defp write("QUARTERLY", interval, parts) do
    write("MONTHLY", 3 * interval, parts)
  end

  defp write(frequency, interval, parts) do
    spaced =
      if interval > 1 do
        "INTERVAL=#{interval}"
      else
        ""
      end

    ["FREQ=#{frequency}", spaced, parts]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(";")
  end

  # RFC 5545 counts an interval from the week or month the rule starts in, so
  # `every other Monday` asked on a Saturday passed over the Monday two days
  # on. It is counted from the first date the line names instead.
  defp anchor(from, frequency, interval, parts) when interval > 1 and parts != "" do
    once = write(frequency, 1, parts) <> ";COUNT=1"

    case occurrences(once, from) do
      {:ok, set} -> first_date(Tempo.IntervalSet.members(set), from)
      {:error, _reason} -> from
    end
  end

  defp anchor(from, _frequency, _interval, _parts) do
    from
  end

  defp first_date([first | _rest], from) do
    start = Tempo.Interval.from(first)

    case Tempo.to_date(start) do
      {:ok, date} -> date
      _no_date -> from
    end
  end

  defp first_date([], from) do
    from
  end

  defp by_day(days, ordinal \\ "") do
    Enum.map_join(days, ",", &"#{ordinal}#{Map.fetch!(@weekday_codes, &1)}")
  end

  # The frequency the line repeats at, read from the unit of time in it.
  #
  # The unit is CLDR's, so this needs no word of any locale: `every month`,
  # `jeden Monat` and `cada mes` all arrive as the same `month` identifier,
  # and a locale this app has never seen works for free.
  # Whether the line names a period longer than a day, adjacency aside.
  #
  # `find_period/2` answers what the line repeats at, which needs the marker
  # standing beside the period; this answers what the line mentions at all,
  # which is what tells `every working day` from `every working month`. Unit
  # tokens only — the Japanese marker-and-period pairings below are single
  # words, and no Japanese phrase puts one beside `平日`.
  defp coarser_period?(tokens) do
    tokens
    |> Enum.filter(&(&1.kind == :unit))
    |> Enum.map(&Map.get(@frequencies, &1.value))
    |> Enum.reject(&is_nil/1)
    |> Enum.any?(&(elem(&1, 0) != "DAILY"))
  end

  # How often the line repeats, and the token that says how far apart when one
  # does. A count stands in front of the period, `every 2 weeks on Monday`, or
  # of the weekday itself, `every other Monday`.
  defp find_spacing(tokens, locale, lexicon) do
    period = find_period(tokens, lexicon)

    case period || {nil, nil} do
      {{_frequency, interval}, _spent} when interval > 1 -> period
      other -> weekday_spacing(tokens, locale, lexicon) || other
    end
  end

  # Only the first day named may be spaced apart, since the rest of its list
  # goes with it. `every Monday and every other Friday` is two rules, and the
  # frequency given it is one that no rule has.
  defp weekday_spacing(tokens, locale, lexicon) do
    within_period? = within_period?(tokens, locale, lexicon)

    spacings =
      for {token, index} <- Enum.with_index(tokens),
          frequency = weekday_frequency(token, locale, lexicon) do
        {frequency, weekday_interval(tokens, index, within_period?, lexicon)}
      end

    case Enum.split_while(spacings, &(not spaced_apart?(&1))) do
      {_together, []} -> nil
      {[], [{frequency, {interval, spent}} | _rest]} -> {{frequency, interval}, spent}
      {_together, [{_frequency, {interval, spent}} | _rest]} -> {{"MIXED", interval}, spent}
    end
  end

  defp spaced_apart?({_frequency, {interval, _spent}}) do
    interval > 1
  end

  defp spaced_apart?({_frequency, nil}) do
    false
  end

  # Mondays come round by the week and working days by the day.
  defp weekday_frequency(token, locale, lexicon) do
    word =
      [token]
      |> words(lexicon)
      |> List.first("")

    cond do
      Lexicon.weekday?(word, lexicon) -> "DAILY"
      WeekdayList.weekday?(String.trim_trailing(word, ","), locale) -> "WEEKLY"
      true -> nil
    end
  end

  # A position in front of a weekday is one in the month, `every first Monday`,
  # but for the second. `every second Monday` is every other one, which is the
  # only way German has to say it, unless the line names a period for it to be
  # second in: `every second Monday of the month`.
  defp weekday_interval(tokens, index, within_period?, lexicon) do
    position = position(preceding(tokens, index - 1), lexicon)

    cond do
      is_nil(position) -> interval_before(tokens, index, lexicon)
      position != 2 or within_period? -> nil
      marker_ends_at?(tokens, index - 2, lexicon) -> {2, index - 1}
      true -> nil
    end
  end

  defp position(%Token{kind: :ordinal, value: value}, _lexicon) do
    value
  end

  defp position(%Token{source: source}, lexicon) do
    case Lexicon.ordinal(String.downcase(source), lexicon) do
      {:ok, position} -> position
      :error -> nil
    end
  end

  defp position(nil, _lexicon) do
    nil
  end

  # Whether the line names a month, or any period of one or longer, which
  # Japanese does inside the marker: `毎月第二月曜日`.
  defp within_period?(tokens, locale, lexicon) do
    words = tokens |> words(lexicon) |> WeekdayList.split(locale)
    {month, month_words} = find_month(words, tokens, locale)

    not is_nil(kept_to(month, month_words, words, lexicon)) or
      Enum.any?(tokens, &(named_period(&1, lexicon) in @holding_periods))
  end

  defp named_period(%Token{kind: :unit, value: unit}, _lexicon) do
    unit
  end

  defp named_period(%Token{source: source}, lexicon) do
    case Lexicon.period(String.downcase(source), lexicon) do
      {:ok, {unit, _interval}} -> unit
      :error -> nil
    end
  end

  defp find_period(tokens, locale) do
    tokens
    |> Enum.with_index()
    |> Enum.find_value(&period_at(&1, tokens, locale))
  end

  defp period_at({%Token{kind: :unit, value: unit}, index}, tokens, locale) do
    scaled(Map.get(@frequencies, unit), interval_before(tokens, index, locale))
  end

  # Japanese writes the marker joined to the period it repeats, so `毎月` is
  # "every month" in one word and there is no unit token beside it to read.
  # The pairing is authored in the lexicon, where the markers themselves
  # already are, and answers with the same CLDR unit identifier `every month`
  # resolves to — so the frequency table above is the only one, and the four
  # Japanese forms are not a second way of saying how often a month comes
  # round.
  defp period_at({%Token{kind: :word} = token, _index}, _tokens, locale) do
    case Lexicon.period(String.downcase(token.source), locale) do
      {:ok, {unit, interval}} -> scaled(Map.get(@frequencies, unit), {interval, nil})
      :error -> nil
    end
  end

  defp period_at({_token, _index}, _tokens, _locale) do
    nil
  end

  defp scaled({frequency, step}, {interval, spent}) do
    {{frequency, step * interval}, spent}
  end

  defp scaled(_frequency, _interval) do
    nil
  end

  # How many periods apart the occurrences fall and the token that says so, or
  # `nil` when the line does not say that the period repeats at all.
  #
  # The marker has to stand immediately in front of the unit, or in front of
  # a count that multiplies it, and that adjacency is doing real work rather
  # than saving a search. A period is a noun like any other, so the line has
  # to say `every` for it to be a recurrence: `last month` and `last week`
  # name one occasion and are prose, and they reach here all the same because
  # `last` is a position the matcher reads, which is what makes the line look
  # recurring in the first place.
  #
  # Between the marker and the period may stand a count, and nothing else.
  # `every other week`, `every second week` and `alle zwei Wochen` all space
  # their occurrences out, and the lexicon reads the word that says so.
  #
  # A word it cannot read stops the line rather than being stepped over,
  # which is what keeps `every single day` from answering daily. Nothing is
  # stepped over for the article forms either: `tous les` is a marker of two
  # words rather than a marker and an article, so `marker_ends_at?/3` reads
  # the pair and the adjacency is as strict as it ever was.
  defp interval_before(tokens, index, locale) do
    repeats = count(preceding(tokens, index - 1), locale)

    cond do
      marker_ends_at?(tokens, index - 1, locale) -> {1, nil}
      repeats && marker_ends_at?(tokens, index - 2, locale) -> {repeats, index - 1}
      true -> nil
    end
  end

  # Whether a recurrence marker ends at `index`.
  #
  # In most locales the marker is one word — `every`, `jeden`, `chaque`,
  # `cada` — and in French and Spanish it is two, because `tous` and `todos`
  # mean "every" only with the definite article behind them: `tous les mois`,
  # `todos los meses`, where `tous mois` is not French at all. So the pair is
  # one entry in the lexicon rather than an article this matcher steps over,
  # and the rule that nothing may stand between the marker and the period
  # still holds — which is what `every single day` depends on.
  defp marker_ends_at?(tokens, index, locale) do
    last = preceding(tokens, index)

    every?(last, locale) or every?(preceding(tokens, index - 1), last, locale)
  end

  # `Enum.at/2` counts from the end of the list for a negative index, which
  # would make the last token of the line look like the one before the first.
  defp preceding(_tokens, index) when index < 0 do
    nil
  end

  defp preceding(tokens, index) do
    Enum.at(tokens, index)
  end

  defp count(%Token{kind: :number, value: value}, _locale) when is_integer(value) and value > 0 do
    value
  end

  defp count(%Token{kind: :ordinal, value: value}, _locale) when value > 1 do
    value
  end

  # A count may be spelled rather than written, and the word carrying it is
  # not always a word token: `second` is a unit of time as well as a position,
  # so `every second week` hands it over as a unit and `cada segundo mes`
  # does the same. The surface form is what is read, whatever the tokenizer
  # made of it, and the lexicon decides whether it counts.
  defp count(%Token{} = token, locale) do
    case Lexicon.interval(String.downcase(token.source), locale) do
      {:ok, count} -> count
      :error -> nil
    end
  end

  defp count(_token, _locale) do
    nil
  end

  defp every?(%Token{} = token, locale) do
    token.source |> String.downcase() |> Lexicon.every?(locale)
  end

  defp every?(_token, _locale) do
    false
  end

  defp every?(%Token{} = first, %Token{} = second, locale) do
    joined = String.downcase("#{first.source} #{second.source}")

    Lexicon.every?(joined, locale)
  end

  defp every?(_first, _second, _locale) do
    false
  end

  # An ordinal may be spelled (`fourth`) or written (`4th`), and its position
  # in the line decides what it means.
  defp find_ordinal(words, tokens, locale) do
    # The words are searched before the tokens so the position found is
    # comparable with the weekday's, which is what decides the ordinal's
    # meaning.
    spelled_ordinal(words, locale) ||
      joined_ordinal(words, locale) ||
      digit_ordinal(words) ||
      ordinal_token(tokens) ||
      {nil, nil}
  end

  defp spelled_ordinal(words, locale) do
    words
    |> Enum.with_index()
    |> Enum.find_value(fn {word, index} -> lexicon_ordinal(word, index, locale) end)
  end

  defp joined_ordinal(words, locale) do
    Enum.find_value(joined_words(words), fn {word, index} ->
      lexicon_ordinal(word, index, locale)
    end)
  end

  defp lexicon_ordinal(word, index, locale) do
    case Lexicon.ordinal(word, locale) do
      {:ok, value} -> {value, index}
      :error -> nil
    end
  end

  defp digit_ordinal(words) do
    words
    |> Enum.with_index()
    |> Enum.find_value(fn {word, index} ->
      if value = written_ordinal(word) do
        {value, index}
      end
    end)
  end

  defp ordinal_token(tokens) do
    tokens
    |> Enum.with_index()
    |> Enum.find_value(fn {token, index} ->
      if token.kind == :ordinal do
        {token.value, index}
      end
    end)
  end

  # The lexicon is keyed by language, so a regional tag reads its parent's
  # vocabulary rather than falling all the way back to English.
  defp lexicon_locale(locale) do
    case Localize.validate_locale(locale) do
      {:ok, tag} -> String.to_existing_atom(to_string(tag.language))
      {:error, _reason} -> :en
    end
  rescue
    ArgumentError -> :en
  end

  # A stated year bounds the rule to that year; otherwise take a handful.
  defp bound(rule, tokens) do
    case find_year(tokens) do
      nil -> "#{rule};COUNT=#{@default_count}"
      year -> "#{rule};UNTIL=#{year}-12-31"
    end
  end

  defp start_date(tokens, options) do
    reference = Keyword.get_lazy(options, :reference_date, &Date.utc_today/0)

    case find_year(tokens) do
      nil -> reference
      year -> Date.new!(year, 1, 1)
    end
  end

  # A four-digit number is a year. A one- or two-digit one is a day of the
  # month — `Friday the 13th`.
  #
  # The year is also looked for inside a date, because the scanner claims one
  # before this ever sees it: `in June 2026` arrives as a single temporal token
  # and not as the word `June` beside the number `2026`. Reading only bare
  # numbers meant the year of `every Monday in June 2026` was silently dropped
  # along with its month, and the phrase answered from today.
  defp find_year(tokens) do
    Enum.find_value(tokens, fn token ->
      cond do
        token.kind == :number and is_integer(token.value) and token.value > 1900 ->
          token.value

        token.kind == :temporal and is_map(token.value) ->
          Map.get(token.value, :year)

        true ->
          nil
      end
    end)
  end

  # A name is looked up exactly as it is written, and nothing is trimmed off a
  # word first. A trailing ordinal suffix once was, and `month` became `mon`:
  # every phrase naming a month but no weekday answered with Mondays.
  #
  # A month name may survive as a word, or may already have been claimed by the
  # date scanner — `November` on its own parses as a date. Look in both places.
  # Returns the month and the words it was read from, so the caller can spend
  # them. A month written as two words takes both.
  defp find_month(words, tokens, locale) do
    find_month_in(Enum.with_index(words), 1, locale) ||
      find_month_in(joined_words(words), 2, locale) ||
      Enum.find_value(tokens, &month_of_token/1) ||
      {nil, []}
  end

  defp find_month_in(words, count, locale) do
    Enum.find_value(words, fn {word, index} ->
      case Months.resolve(word, locale) do
        {:ok, month} -> {month, Enum.to_list(index..(index + count - 1))}
        :error -> nil
      end
    end)
  end

  defp month_of_token(%{kind: :temporal, value: value}) when is_map(value) do
    case Map.get(value, :month) do
      nil -> nil
      month -> {month, []}
    end
  end

  defp month_of_token(_token) do
    nil
  end

  @doc """
  Materialises a recurrence into the dates it names.

  ### Arguments

  * `rule` - an RFC 5545 rule string.

  * `from` - the date to start searching at.

  ### Returns

  * `{:ok, interval_set}` on success, or `{:error, reason}`.

  """
  @spec occurrences(String.t(), Date.t()) :: {:ok, Tempo.t()} | {:error, term()}
  def occurrences(rule, %Date{} = from) do
    # Tempo 2 returns a tuple from every conversion that can fail, so the
    # starting date is unwrapped before the rule is built. Passed through as a
    # tuple it reached the rule as `{:ok, ~o"..."}` and was refused.
    with {:ok, start} <- Tempo.from_elixir(from) do
      recurrence = Tempo.RRule.parse!(rule, from: start)

      Tempo.to_interval(recurrence)
    end
  rescue
    # A rule the library rejects must show no answer, not take the sheet down.
    exception -> {:error, exception}
  end
end
