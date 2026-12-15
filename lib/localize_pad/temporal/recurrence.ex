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

  One narrow exception is made to the CLDR names. `tous les lundis` is how a
  French speaker says "every Monday" and CLDR holds only `lundi`, so each name
  also answers to itself plus an `s`. That is the trailing-`s` heuristic that
  went badly wrong when it was tried on units, and the difference is scope:
  there it retried every unresolved word against thousands of aliases, here it
  adds seven entries to a table of seven inside a line already known to be a
  recurrence.

  ## Japanese needs no spaces

  `毎週月曜日` is one run of characters that the tokenizer segments into 毎週
  and 月曜日 using the locale's own vocabulary, at which point the marker and
  the day name are ordinary tokens and everything above applies unchanged.

  ## Answers are sets

  A recurrence has no single answer, so this returns a `Tempo.IntervalSet`.
  The count is bounded because most rules are infinite; see `@default_count`.

  """

  alias LocalizePad.{Lexicon, Token}
  alias LocalizePad.Temporal.Recurrence.Names

  # Enough occurrences to answer "when is the next one" and see the pattern,
  # few enough to render in a margin. A stated year bounds it instead.
  @default_count 5

  @weekday_codes %{1 => "MO", 2 => "TU", 3 => "WE", 4 => "TH", 5 => "FR", 6 => "SA", 7 => "SU"}

  # Monday to Friday. The working week is the reader's territory's business in
  # `LocalizePad.Temporal.Workdays`, which asks CLDR; a recurrence rule has to
  # name the days in the rule itself, and RFC 5545 has nowhere to say "the
  # working week" instead.
  @working_week "MO,TU,WE,TH,FR"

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
  # a longer interval of one that does.
  #
  # Nothing shorter than a day: a recurrence here answers with dates, and the
  # phrase is counted from a date with no time of day in it, so `every hour`
  # has nothing to count from and still reads as prose.
  @frequencies %{
    "day" => {"DAILY", 1},
    "week" => {"WEEKLY", 1},
    "month" => {"MONTHLY", 1},
    "year" => {"YEARLY", 1},
    "quarter" => {"MONTHLY", 3},
    "decade" => {"YEARLY", 10},
    "century" => {"YEARLY", 100}
  }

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
    words = words(tokens)

    if recurring?(words, tokens, lexicon_locale(locale)) do
      build(words, tokens, locale, options)
    else
      :error
    end
  end

  # The words of the line, taken from inside each token rather than one per
  # token. A token may hold several — `4th Thursday` is one temporal token —
  # and the ordinal and the weekday in it are what mark the line as recurring.
  defp words(tokens) do
    Enum.flat_map(tokens, fn token ->
      token.source |> String.downcase() |> String.split(~r/\s+/u, trim: true)
    end)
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

  defp build(words, tokens, locale, options) do
    with {:ok, rule} <- rule(words, tokens, locale) do
      {:ok, {:recurrence, bound(rule, words, tokens), start_date(tokens, options)}}
    end
  end

  defp rule(words, tokens, locale) do
    {month, month_words} = find_month(words, tokens, locale)

    # A Japanese month is a number and its counter — `11月` — and CLDR's
    # abbreviation for Monday is that same counter on its own. Once the pair
    # has been read as November its words are spent, so they are blanked
    # before the weekday is looked for. Left in, `11月の第4木曜日` found
    # Monday inside November, which put the weekday before the ordinal and
    # answered with the 4th of every month instead of the 4th Thursday.
    remaining = blank(words, month_words)

    lexicon = lexicon_locale(locale)
    {ordinal, ordinal_position} = find_ordinal(remaining, tokens, lexicon)
    weekday_position = position_of_weekday(remaining, locale)

    compose(%{
      weekday: find_weekday(remaining, locale),
      month: month,
      ordinal: ordinal,
      # Whether the ordinal names a position or a day of the month comes down
      # to where it sits. `4th Thursday` puts it before the weekday and means
      # the fourth one; `Friday the 13th` puts it after and means the 13th day.
      trailing?: !!(ordinal && weekday_position && ordinal_position > weekday_position),
      weekdays?: weekday?(remaining, lexicon),
      coarser_period?: coarser_period?(tokens),
      # The lexicon locale, not the sheet's: `en-GB` has no vocabulary of its
      # own and reads English's, exactly as the ordinal and the weekday above
      # do. Given the tag as it stands, `every second week` and `隔月` were
      # read in `en` and `ja` and nowhere else — the sheet's default locale
      # here is `en-GB`, so the app's own default read neither.
      period: find_period(tokens, lexicon)
    })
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
  defp compose(%{weekday: weekday, ordinal: day, trailing?: true})
       when is_binary(weekday) and is_integer(day) do
    {:ok, "FREQ=MONTHLY;BYMONTHDAY=#{day};BYDAY=#{weekday}"}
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
  defp compose(%{weekday: weekday, ordinal: ordinal})
       when is_binary(weekday) and is_integer(ordinal) and
              not (ordinal in -5..-1 or ordinal in 1..5) do
    :error
  end

  # `4th Thursday of November` — Thanksgiving, as a rule.
  defp compose(%{weekday: weekday, month: month, ordinal: ordinal})
       when is_binary(weekday) and is_integer(month) and is_integer(ordinal) do
    {:ok, "FREQ=YEARLY;BYMONTH=#{month};BYDAY=#{ordinal}#{weekday}"}
  end

  # `last weekday of every month` — every weekday expanded, then the last.
  defp compose(%{ordinal: ordinal, weekdays?: true}) when is_integer(ordinal) do
    {:ok, "FREQ=MONTHLY;BYDAY=#{@working_week};BYSETPOS=#{ordinal}"}
  end

  defp compose(%{weekday: weekday, ordinal: ordinal})
       when is_binary(weekday) and is_integer(ordinal) do
    {:ok, "FREQ=MONTHLY;BYDAY=#{ordinal}#{weekday}"}
  end

  # `every Monday in June` — every Monday, but only in that month. Without
  # this the month was read and then dropped: the phrase fell through to the
  # weekly rule below and answered with the next five Mondays from today,
  # which is a plausible-looking answer to a question nobody asked.
  defp compose(%{weekday: weekday, month: month})
       when is_binary(weekday) and is_integer(month) do
    {:ok, "FREQ=YEARLY;BYMONTH=#{month};BYDAY=#{weekday}"}
  end

  defp compose(%{weekday: weekday}) when is_binary(weekday) do
    {:ok, "FREQ=WEEKLY;BYDAY=#{weekday}"}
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
  defp compose(%{weekdays?: true, coarser_period?: false}) do
    {:ok, "FREQ=WEEKLY;BYDAY=#{@working_week}"}
  end

  # `every month` — a period with nothing else said about it repeats on its
  # own terms, from the day the question is asked on. Last in the group, so a
  # phrase that also names a weekday or a position keeps the richer reading:
  # `last weekday of every month` names a month here too, and is the last
  # weekday of it rather than simply monthly.
  defp compose(%{period: {frequency, 1}, weekdays?: false}) do
    {:ok, "FREQ=#{frequency}"}
  end

  defp compose(%{period: {frequency, interval}, weekdays?: false}) when interval > 1 do
    {:ok, "FREQ=#{frequency};INTERVAL=#{interval}"}
  end

  defp compose(_facts), do: :error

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
      {:ok, {unit, interval}} -> scaled(Map.get(@frequencies, unit), interval)
      :error -> nil
    end
  end

  defp period_at({_token, _index}, _tokens, _locale) do
    nil
  end

  defp scaled({frequency, step}, interval) when is_integer(interval) do
    {frequency, step * interval}
  end

  defp scaled(_frequency, _interval) do
    nil
  end

  # How many periods apart the occurrences fall, or `nil` when the line does
  # not say that the period repeats at all.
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
      marker_ends_at?(tokens, index - 1, locale) -> 1
      repeats && marker_ends_at?(tokens, index - 2, locale) -> repeats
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

  defp position_of_weekday(words, locale) do
    names = names_for(locale, :days)

    words
    |> Enum.with_index()
    |> Enum.find_value(fn {word, index} ->
      if Map.has_key?(names, word), do: index
    end)
  end

  defp weekday?(words, locale), do: Enum.any?(words, &Lexicon.weekday?(&1, locale))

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
  defp bound(rule, _words, tokens) do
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

  # A weekday name is looked up exactly as it is written, and nothing is
  # trimmed off a word first.
  #
  # Until 2026-12-15 a trailing `st`, `nd`, `rd` or `th` was stripped before
  # every name lookup here, in `position_of_weekday/2` and in `find_month/3`,
  # on the grounds that an ordinal suffix should not defeat one. It cannot: no
  # locale writes a weekday or a month with an ordinal suffix, and the only
  # words that carry one are digits, which are not names either. So the strip
  # never found anything, and the suite passed unchanged with it removed.
  #
  # What it did instead was invent Mondays. `month` ends in `th`, CLDR's
  # abbreviation for Monday is `mon`, and so every phrase naming a month but
  # no weekday found one: `every month` answered five *weekly* dates on
  # Mondays, `last month` and `first month` answered the last and first Monday
  # of each month, and `last day of the month` answered the last Monday rather
  # than the last day. Each of those now says it cannot read the line, which
  # is what the other periods have always said — `every week`, `every day` and
  # `every year` have never had a frequency rule, and `last week`, `last year`
  # and `next month` are prose.
  defp find_weekday(words, locale) do
    names = names_for(locale, :days)

    Enum.find_value(words, fn word ->
      case Map.fetch(names, word) do
        {:ok, index} -> Map.fetch!(@weekday_codes, index)
        :error -> nil
      end
    end)
  end

  # A month name may survive as a word, or may already have been claimed by the
  # date scanner — `November` on its own parses as a date. Look in both places.
  # Returns the month and the words it was read from, so the caller can spend
  # them. A month written as two words takes both.
  defp find_month(words, tokens, locale) do
    names = names_for(locale, :months)

    single =
      words
      |> Enum.with_index()
      |> Enum.find_value(fn {word, index} ->
        if month = Map.get(names, word) do
          {month, [index]}
        end
      end)

    joined =
      Enum.find_value(joined_words(words), fn {word, index} ->
        if month = Map.get(names, word) do
          {month, [index, index + 1]}
        end
      end)

    single || joined || Enum.find_value(tokens, &month_of_token/1) || {nil, []}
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

  # Name-to-index maps built from CLDR, so recurrence vocabulary is localized
  # without a word of it being written here. The table is built when
  # `Recurrence.Names` compiles; it was read lazily and kept in
  # `:persistent_term`, which wrote — and so collected the whole node — once
  # per locale while serving requests.
  #
  # A caller may pass an atom, a string, or a tag from `Localize.get_locale/0`,
  # and `Names.get/2` normalises all three to the id it is keyed by.
  defp names_for(locale, kind) do
    Names.get(locale, kind)
  end

  # `tous les lundis` is how a French speaker says "every Monday", and CLDR
  # holds only `lundi`. Adding `name <> "s"` covers French and English and is
  # inert elsewhere — Spanish weekdays already end in `s` and German ones take
  # the same form adverbially.
  #
  # This is the trailing-`s` heuristic that went badly wrong when it was
  # applied to units, and the difference is the scope. There it retried every
  # unresolved word against a table of thousands, and turned `nights` into a
  # quantity. Here it adds seven entries to a table of seven, inside a line
  # already known to be a recurrence, and `Map.put_new` means a name that is
  # genuinely another day's plural keeps its own meaning.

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
