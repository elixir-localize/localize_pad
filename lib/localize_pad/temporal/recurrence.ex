defmodule LocalizePad.Temporal.Recurrence do
  @moduledoc """
  Recurring dates: `every Friday the 13th`, `4th Thursday of November`,
  `last weekday of every month`.

  ## Why this is worth having

  Soulver has no recurrence at all, and it is the clearest case of a question
  people genuinely ask that a notepad calculator has never answered. "When is
  the next Friday the 13th" is a lookup in a calendar app and a one-liner here.

  ## Phrases in, RRULE out

  Every phrase compiles to an RFC 5545 rule string and is handed to
  `Tempo.RRule.parse!/2`. Nothing about recurrence is implemented here — the
  whole job is turning English into a rule the library already understands,
  which is why the module is mostly tables.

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

  # An ordinal written in digits — `4th`, `13th`. No locale spells these, and
  # the tokenizer no longer hands them over on their own: Calendrical 2 reads
  # `4th Thursday` as one date expression, so the ordinal and the weekday
  # arrive inside a single token's source rather than as two tokens.
  @written_ordinal ~r/^(\d+)(?:st|nd|rd|th)$/u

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

    {ordinal, ordinal_position} = find_ordinal(remaining, tokens, lexicon_locale(locale))
    weekday_position = position_of_weekday(remaining, locale)

    compose(%{
      weekday: find_weekday(remaining, locale),
      month: month,
      ordinal: ordinal,
      # Whether the ordinal names a position or a day of the month comes down
      # to where it sits. `4th Thursday` puts it before the weekday and means
      # the fourth one; `Friday the 13th` puts it after and means the 13th day.
      trailing?: !!(ordinal && weekday_position && ordinal_position > weekday_position),
      weekdays?: weekday?(remaining, lexicon_locale(locale))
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

  # `4th Thursday of November` — Thanksgiving, as a rule.
  defp compose(%{weekday: weekday, month: month, ordinal: ordinal})
       when is_binary(weekday) and is_integer(month) and is_integer(ordinal) do
    {:ok, "FREQ=YEARLY;BYMONTH=#{month};BYDAY=#{ordinal}#{weekday}"}
  end

  # `last weekday of every month` — every weekday expanded, then the last.
  defp compose(%{ordinal: ordinal, weekdays?: true}) when is_integer(ordinal) do
    {:ok, "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=#{ordinal}"}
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

  defp compose(_facts), do: :error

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
