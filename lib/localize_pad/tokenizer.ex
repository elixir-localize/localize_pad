defmodule LocalizePad.Tokenizer do
  @moduledoc """
  Turns a line of text into a list of `LocalizePad.Token`.

  ## The forgiving part

  The defining property of a notepad calculator is that prose and calculation
  mix freely, and words the engine does not recognise are *discarded rather
  than fatal*. `$19 for breakfast + $22 for the uber` is a working line whose
  answer is 41; `for breakfast` and `for the uber` simply carry no arithmetic
  meaning. This module therefore never fails on unrecognised input — words it
  cannot classify become `:word` tokens and the parser decides whether they are
  variable references or noise.

  ## Numbers come first, and they come from CLDR

  Number extraction is delegated to `Localize.Number.Parser.scan/2`, which
  splits a string into numbers and text runs using the locale's own decimal and
  grouping separators and transliterating non-Latin digits. This is what makes
  `1.234,5 Meter` read as 1234.5 under `:de` and as something quite different
  under `:en` — and it is why the locale must be threaded through every call
  rather than assumed.

  ## Ambiguity is preserved, not resolved

  Where a word has more than one reading — `in` as the conversion keyword and
  as `inch` — both are recorded on the token. See `LocalizePad.Token`.

  ## Source offsets

  Every token records where in the line it was read from, which is what editor
  decoration needs — highlighting, hover-to-peek, click-an-answer-to-reference
  all start from mapping a character position back to the token covering it.

  A number's source *text* is genuinely unrecoverable from `scan/2`, because
  `"02"` and `"2"` both arrive as `2`. Its *span* is not: the text runs come
  back verbatim, so locating the next one leaves a gap, and the gap is exactly
  the number that was consumed there. `"02"` therefore ends up with a token
  whose value is `2` and whose span is two bytes wide — which is what an editor
  wants, and what reconstructing the text from the value would have got wrong.

  A token built from several — `@` and `3` into a line reference — covers what
  all of them covered. A token whose source was rewritten rather than sliced is
  left unplaced rather than guessed at; an editor can skip what it cannot
  locate, but it cannot un-highlight a wrong guess.

  """

  alias Almanac.Text
  alias LocalizePad.{Currency, Lexicon, SalesTax, Token, Units}
  alias LocalizePad.Temporal.{Scanner, TimeRange, Zones}
  alias LocalizePad.Tokenizer.{CalendarTarget, Punctuation, TimeOfDay}

  # Multi-character operators must be tried before their single-character
  # prefixes, hence "->" and "**" first. The `u` modifier is required: without
  # it the character class matches bytes, and `×` (two UTF-8 bytes) is torn in
  # half rather than recognised.
  # `-` is the one operator that is also a word-forming character. `well-being`
  # is not a subtraction, and splitting it produced arithmetic from the wreckage
  # — `well-being + 5` answered `-5`. So a hyphen is an operator unless it has
  # a letter on both sides, which is the shape of a compound word rather than a
  # calculation.
  #
  # Numbers never reach this test: `Localize.Number.Parser.scan/2` has already
  # read `19-22` as two numbers and `après-demain` as one string, so the only
  # hyphens left to judge are the ones inside text.
  @operator_pattern ~r/(->|\*\*|[+*\/^()=,;×÷%]|(?<!\p{L})-|-(?!\p{L}))/u

  # `GMT+2`, `UTC −4`, `UTC+5:30`, and `+02:00` on its own. A space may stand
  # before the sign and not after it: `6pm UTC + 2 hours` is a sum.
  @offset_zone ~r/(?<![\p{L}\p{N}])(?:(?:GMT|UTC)\s?[-+−]\d{1,2}(?::?\d\d)?|(?<=\s)[-+−]\d\d:\d\d)(?![\p{L}\p{N}:]|[.,]\d)/iu

  @operators %{
    "+" => :plus,
    "-" => :minus,
    "*" => :times,
    "×" => :times,
    "**" => :power,
    "/" => :divide,
    "÷" => :divide,
    "^" => :power,
    "(" => :lparen,
    ")" => :rparen,
    "=" => :assign,
    "," => :comma,
    ";" => :semicolon,
    "%" => :percent
  }
  # The suffixes English writes an ordinal with. Which number takes which is
  # CLDR's business, not this list's — see `written_ordinal?/2`.
  @ordinal_suffixes ~w(st nd rd th)

  # A tax may be more than one token, and for two different reasons. `sales
  # tax` is two words in English, and `消費税` is one word that the segmenter's
  # dictionary hands back as `消費` and `税` — so both are matched over runs of
  # word tokens rather than one at a time, exactly as zone names are. Until
  # this existed, `sales tax` was in the vocabulary and could never match.
  #
  # Longest run first, so a two-word name is not lost to a one-word one.
  @maximum_tax_words 2

  # `New York` and `Hong Kong` are two words each, so zone names are matched
  # over runs of word tokens rather than one at a time. Longest run first, so
  # `New York` wins over a hypothetical `York`.
  @maximum_zone_words 3

  # `this month`, `le trimestre prochain`, 今四半期 — a locale names a period
  # relative to today in two or three words where it names a day in one, so
  # the words are rejoined into a phrase before anything is classified. Three
  # is the longest CLDR writes for any language of the lexicon, which a test
  # holds to.
  #
  # Only runs of two and longer are tried: a one-word deictic needs no
  # rejoining, and joining a run of one would let `to day` become `today`.
  @maximum_deictic_words 3

  # The articles and prepositions a locale puts between a position and the
  # period it sits inside: `of the` in English, and one word in every other
  # locale we ship — `des`, `du`, `del`, `im`. Two is the longest of them, and
  # anything longer is a sentence rather than a phrase, so claiming it would
  # join words that were never a date.
  #
  # None of these words is authored, and none has to be understood. It is
  # enough that a position stands on one side of the run and a period on the
  # other, which is why `letzter Tag des Monats` needs no German vocabulary.
  @maximum_bridge_words 2

  # The periods a day can be counted inside, by CLDR's unit identifier rather
  # than by a word, so `month`, `Monat`, `mois` and `mes` all arrive here as
  # the same key.
  #
  # A week is absent for the reason `LocalizePad.Temporal` gives: the week a
  # reader means begins on the day their own locale begins it, which is not
  # the week a `Tempo` holds.
  @periods %{"month" => :month, "year" => :year, "quarter" => :quarter}

  # Languages written without word spaces. Splitting on whitespace yields one
  # enormous token, so these are segmented against the locale's own vocabulary
  # instead.
  @unspaced ~w(ja zh th ko lo km my)

  @doc """
  Tokenizes a line of text.

  ### Arguments

  * `input` - the line to tokenize.

  * `options` - a keyword list of options.

  ### Options

  * `:locale` - the locale whose number format and operator lexicon apply.
    Defaults to `Localize.get_locale/0`.

  ### Returns

  * `{:ok, tokens}`. Tokenizing never fails: input that cannot be interpreted
    yields `:word` tokens rather than an error, because a notepad line is
    prose until proven otherwise.

  ### Examples

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("3 meters", locale: :en)
      iex> Enum.map(tokens, &{&1.kind, &1.value})
      [{:number, 3}, {:unit, "meter"}]

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("2 + 2", locale: :en)
      iex> Enum.map(tokens, &{&1.kind, &1.value})
      [{:number, 2}, {:operator, :plus}, {:number, 2}]

  """
  @spec tokenize(String.t(), keyword()) :: {:ok, [Token.t()]}
  def tokenize(input, options \\ []) when is_binary(input) do
    input = Text.scrub(input)
    locale = Keyword.get_lazy(options, :locale, &Localize.get_locale/0)

    # Dates and times are claimed from the raw text before the number scanner
    # runs, because a date's digits must not be broken up into arithmetic. See
    # `LocalizePad.Temporal.Scanner` for why the shape filter there is what
    # keeps `2026 + 1` a sum rather than a date.
    tokens =
      input
      |> Scanner.scan(locale: locale)
      |> place_chunks(locale)
      |> mark_ranges()
      |> join_line_references()
      |> join_units(locale)
      |> join_ordinals()
      |> join_day_of_month(locale)
      |> TimeOfDay.join(lexicon_locale(locale))
      |> join_percentages()
      |> join_money(locale)
      |> mark_currencies(locale)
      # Taxes first: British English also reads `GST` as Gulf Standard Time.
      |> join_taxes(locale)
      |> join_zones(locale)
      |> Punctuation.join()
      |> CalendarTarget.mark(locale, lexicon_locale(locale))
      |> mark_currency_names(locale)
      |> mark_preferences(locale)
      |> promote_everyday()

    {:ok, tokens}
  end

  # `9:00-17:00` and `June 15 – June 17` are what `to` says between them. A
  # hyphen with a space on both sides is left as the minus sign it may be.
  defp mark_ranges([%Token{kind: :temporal} = from, dash, %Token{kind: :temporal} = to | rest]) do
    if range_dash?(from, dash, to) do
      [from, %{dash | kind: :keyword, value: :to} | mark_ranges([to | rest])]
    else
      [from, dash | mark_ranges([to | rest])]
    end
  end

  defp mark_ranges([token | rest]) do
    [token | mark_ranges(rest)]
  end

  defp mark_ranges([]) do
    []
  end

  defp range_dash?(from, %Token{source: source} = dash, to) when source in ["-", "−"] do
    from.start + from.length == dash.start or dash.start + dash.length == to.start
  end

  defp range_dash?(_from, %Token{source: source}, _to) do
    TimeRange.typographic?(source)
  end

  # The chunks concatenate to the input, so a running cursor is enough to know
  # where each one starts.
  defp place_chunks(chunks, locale) do
    {tokens, _cursor} =
      Enum.flat_map_reduce(chunks, 0, fn
        {:temporal, fields, source}, cursor ->
          token = :temporal |> Token.new(fields, source) |> Token.at(cursor, byte_size(source))

          {[token], cursor + byte_size(source)}

        {:text, text}, cursor ->
          {tokenize_offsets(text, locale, cursor), cursor + byte_size(text)}
      end)

    tokens
  end

  # `GMT+2` is one zone, where the number scanner would make a zone, a sign and
  # a number of it. What is around it is read as it would be without it.
  defp tokenize_offsets(text, locale, cursor) do
    {tokens, _cursor} =
      @offset_zone
      |> Regex.split(text, include_captures: true)
      |> Enum.chunk_every(2)
      |> Enum.flat_map_reduce(cursor, fn [text | offset], cursor ->
        next = cursor + byte_size(text)
        tokens = tokenize_text(text, locale, cursor)

        {tokens ++ tokenize_offset(offset, locale, next), next + length_of(offset)}
      end)

    tokens
  end

  # What the split puts after each run of text, and nothing after the last.
  defp tokenize_offset([], _locale, _cursor) do
    []
  end

  defp tokenize_offset([source], locale, cursor) do
    source
    |> Zones.resolve(locale)
    |> offset_zone(source, locale, cursor)
  end

  defp length_of([]) do
    0
  end

  defp length_of([source]) do
    byte_size(source)
  end

  defp offset_zone({:ok, zone}, source, _locale, cursor) do
    [:zone |> Token.new(zone, source) |> Token.at(cursor, byte_size(source))]
  end

  defp offset_zone(:error, source, locale, cursor) do
    tokenize_text(source, locale, cursor)
  end

  defp tokenize_text(text, locale, offset) do
    # `lenient: false`, and the default is `true`. Lenient follows TR35, which
    # says to ignore every [:Zs:] character — correct when the caller has
    # asserted the whole string is a number, and wrong here, where a line is
    # prose until proven otherwise. `articles 19 22 et 23` reads as `1922`
    # under lenient and as two article numbers under this.
    #
    # Strict is not less capable: it accepts a space as a group separator
    # wherever the digits form a legal group for the locale, so `1 234,5`,
    # `12 345` and `1 234 567` all read as one number in French. It declines
    # only the shapes that were never a grouping.
    case Localize.Number.Parser.scan(text, locale: locale, lenient: false) do
      elements when is_list(elements) ->
        elements
        |> element_spans(text)
        |> Enum.flat_map(&tokenize_span(&1, text, locale, offset))

      # `scan/2` returns an error tuple for an unknown locale or oversized
      # input. Neither should take a sheet down, so the line simply produces
      # no tokens and evaluates to no answer.
      {:error, _exception} ->
        []
    end
  end

  # `scan/2` hands back numbers already parsed, which loses their text — `"02"`
  # and `"2"` both arrive as `2`. The *spans* survive, though: the text runs
  # come back verbatim, so each one can be located exactly, and a number is
  # whatever sits in the gap before the next of them.
  #
  # Numbers *can* arrive adjacent, which an earlier version of this asserted
  # they could not: `2026-07-03` scans as `[2026, -7, -3]`, the hyphens read as
  # signs rather than separators. Two numbers sharing one gap cannot be told
  # apart — nothing here knows where `-07` ends and `-03` begins — so they are
  # left unplaced rather than guessed at, on the same principle as everything
  # else here: an editor can skip what it cannot locate, but it cannot
  # un-highlight a wrong guess.
  defp element_spans(elements, text, cursor \\ 0)

  defp element_spans([], _text, _cursor), do: []

  defp element_spans([element | rest], text, cursor) when is_binary(element) do
    case locate(text, element, cursor) do
      {:ok, start, length} ->
        [{element, start, length} | element_spans(rest, text, start + length)]

      :error ->
        [{element, nil, nil} | element_spans(rest, text, cursor)]
    end
  end

  defp element_spans(elements, text, cursor) do
    {numbers, rest} = Enum.split_while(elements, &(not is_binary(&1)))
    finish = next_text_start(rest, text, cursor)

    case numbers do
      [only] -> [{only, cursor, finish - cursor} | element_spans(rest, text, finish)]
      several -> Enum.map(several, &{&1, nil, nil}) ++ element_spans(rest, text, finish)
    end
  end

  defp next_text_start([following | _rest], text, cursor) when is_binary(following) do
    case locate(text, following, cursor) do
      {:ok, start, _length} -> start
      :error -> byte_size(text)
    end
  end

  defp next_text_start(_none, text, _cursor), do: byte_size(text)

  defp locate(text, fragment, cursor) when cursor <= byte_size(text) do
    case :binary.match(text, fragment, scope: {cursor, byte_size(text) - cursor}) do
      {start, length} -> {:ok, start, length}
      :nomatch -> :error
    end
  end

  defp locate(_text, _fragment, _cursor), do: :error

  defp tokenize_span({element, nil, _length}, _text, locale, _offset) do
    tokenize_element(element, locale)
  end

  defp tokenize_span({element, start, length}, text, locale, offset) do
    element
    |> tokenize_element(locale)
    |> place_in(slice(text, start, length), offset + start, not is_binary(element))
  end

  # Belt and braces. Every span above is computed from `text` itself, but this
  # sits on the render path and a slice that ran off the end would raise rather
  # than lose a colour.
  defp slice(text, start, length) do
    available = max(byte_size(text) - start, 0)

    binary_part(text, min(start, byte_size(text)), min(max(length, 0), available))
  end

  # Every token a text run produces carries a verbatim slice of it, and they
  # come out in order, so locating each in turn from a running cursor places
  # them all. A number produces one token, which covers the whole span
  # including any leading zero its value no longer records.
  defp place_in(tokens, source, offset, number?)

  defp place_in([token], source, offset, true) do
    [Token.at(token, offset, byte_size(source))]
  end

  defp place_in(tokens, source, offset, _number?) do
    {placed, _cursor} =
      Enum.map_reduce(tokens, 0, fn token, cursor ->
        remaining = byte_size(source) - cursor

        case :binary.match(source, token.source, scope: {cursor, remaining}) do
          {start, length} ->
            {Token.at(token, offset + start, length), start + length}

          # A token whose source was rewritten rather than sliced — the `->`
          # spelling of `to`, say. Leaving it unplaced is right: an editor can
          # skip what it cannot locate, but it cannot un-highlight a guess.
          :nomatch ->
            {token, cursor}
        end
      end)

    placed
  end

  # A line reference is written `@3` — "the answer on line 3". The number
  # scanner splits it into a stray `@` and the number, so put it back together
  # here rather than teaching the scanner about it.
  defp join_line_references([
         %Token{kind: :word, source: "@"} = at,
         %Token{kind: :number, value: line} = number | rest
       ])
       when is_integer(line) do
    # `@ 7%` is "at seven percent", not a reference to line 7. A percent sign
    # immediately after the number settles it.
    case rest do
      [%Token{kind: :operator, value: :percent} | _more] ->
        [at, number | join_line_references(rest)]

      _otherwise ->
        reference = Token.covering(Token.new(:line_ref, line, "@#{line}"), [at, number])

        [reference | join_line_references(rest)]
    end
  end

  defp join_line_references([token | rest]), do: [token | join_line_references(rest)]
  defp join_line_references([]), do: []

  # `3 mètres carrés` is square metres, and `mètres` alone is a unit too, so a
  # name read one word at a time converted an area as though it were a length.
  # The whole name outranks its parts, so the longest run of the line's own
  # text that is a unit is one token. Matching text also finds the names that
  # Japanese writes without spaces and its dictionary splits, `平方フィート`
  # among them.
  #
  # It runs before anything can claim a part: `100` in `litres aux 100 km` is
  # a number, and `par` in `mètres par seconde` an operator.
  defp join_units([], _locale), do: []

  defp join_units([token | rest] = tokens, locale) do
    case longest_unit(tokens, locale) do
      {:ok, unit, source, consumed} ->
        joined = Token.covering(Token.new(:unit, unit, source), Enum.take(tokens, consumed))

        [joined | tokens |> Enum.drop(consumed) |> join_units(locale)]

      :error ->
        [token | join_units(rest, locale)]
    end
  end

  # A name begins with a word. CLDR's list has parts of names in it, such as
  # `of glucose`, and one of those would take the `of` out of `10% of glucose`.
  #
  # The reader's own language is asked first, and then English, which reads on
  # every sheet as its abbreviations do.
  defp longest_unit([%Token{kind: kind, source: source} | _rest] = tokens, locale)
       when kind in [:word, :unit] do
    Enum.find_value([locale, :en], :error, fn language ->
      if Almanac.Units.opens?(source, language) do
        longest_unit_in(tokens, language)
      end
    end)
  end

  defp longest_unit(_tokens, _locale) do
    :error
  end

  defp longest_unit_in(tokens, language) do
    tokens
    |> Token.runs(Almanac.Units.maximum_length(language))
    |> Enum.find_value(&unit_named(&1, language))
  end

  # One token has been classified already, by rules a whole name does not need:
  # `nights` is prose until its line converts something.
  defp unit_named({_source, 1}, _language) do
    nil
  end

  defp unit_named({source, count}, language) do
    case Almanac.Units.resolve(source, language) do
      {:ok, unit} -> {:ok, unit, source, count}
      :error -> nil
    end
  end

  # `4th` reaches here as the number 4 and a stray `th`, because the number
  # scanner takes the digits and leaves the suffix behind. Ordinals matter for
  # recurrence phrases — `4th Thursday of November` — so put them back
  # together.
  defp join_ordinals([]), do: []

  # The suffix may already have been classified. `st` is Unity's abbreviation
  # for the stone, so `1st` arrived here as the number 1 and a unit and left
  # the same way, which made `1st`, `21st` and `31st` weights in every locale
  # — `1st Monday` survived only in `en`, where the date scanner claims the
  # pair before this runs, and refused in `en-GB`, the sheet's own default.
  defp join_ordinals([
         %Token{kind: :number, value: value} = number,
         %Token{kind: kind} = suffix | rest
       ])
       when is_integer(value) and kind in [:word, :unit] do
    if ordinal?(number, suffix) do
      written = Token.new(:ordinal, value, "#{value}#{suffix.source}")

      [Token.covering(written, [number, suffix]) | join_ordinals(rest)]
    else
      [number | join_ordinals([suffix | rest])]
    end
  end

  defp join_ordinals([token | rest]), do: [token | join_ordinals(rest)]

  # Whether a number and the word behind it are one written ordinal.
  #
  # Reading the suffix alone was enough while only a word could carry one.
  # Now that a unit can, the two readings have to be told apart, and both of
  # the tests below are what does it: `1 st` and `10 st` are weights a
  # British sheet writes every day, and so is `10st`.
  defp ordinal?(%Token{value: value} = number, %Token{source: source} = suffix) do
    String.downcase(source) in @ordinal_suffixes and flush?(number, suffix) and
      written_ordinal?(value, source)
  end

  # A suffix belongs to the digits only when it is written against them.
  # `1st` is the first of something; `1 st` is a stone.
  defp flush?(%Token{start: start, length: length}, %Token{start: at})
       when is_integer(start) and is_integer(length) and is_integer(at) do
    start + length == at
  end

  defp flush?(_number, _suffix) do
    false
  end

  # Whether the number takes that suffix at all. English writes `1st` and
  # `21st` but `11th` and `10th`, so without this `10st` would have become an
  # ordinal the moment a unit was allowed to carry one.
  #
  # CLDR writes the form, so there is no table of suffixes and their
  # exceptions here. It is asked in English because `@ordinal_suffixes` is
  # English and always has been: a French sheet writes `1er` and a German one
  # `erste`, and neither reaches this scanner. Comparing the end of the form
  # rather than the whole of it keeps a grouping separator out of it, since
  # CLDR writes the thousandth as `1,000th`.
  defp written_ordinal?(value, suffix) do
    case Localize.Number.to_string(value, locale: :en, format: :ordinal) do
      {:ok, written} -> String.ends_with?(written, String.downcase(suffix))
      {:error, _reason} -> false
    end
  end

  # `1st of June` is the first day of June, and `last day of the month` is the
  # last day of this one. The date scanner can claim neither: `1st June` is one
  # run of text it reads whole, and every word a reader puts between the
  # position and the period breaks that run. The pieces then arrive apart, the
  # parser no longer knows the `1st` was an ordinal — it reaches there as the
  # plain number 1 — and the phrase it builds has nothing to evaluate it. The
  # spelled forms were worse: `first` was dropped on the floor and `first of
  # June` answered with the bare month, while `last day of June` refused
  # outright because the `day` between the position and the `of` was read as a
  # quantity rather than as the noun the position counts.
  #
  # Putting the pieces back together here rather than teaching the parser a
  # new node means a day written against a month the reader named is the token
  # `1st June` already produces, so the year, the formatting and the
  # arithmetic come with it unchanged.
  #
  # A line that says `every` is asking for a series, so none of it is claimed
  # here: `every last day of the month` is a rule rather than the 31st of
  # December, and one date in place of it answers a question nobody asked.
  # `LocalizePad.Temporal.Recurrence` compiles the forms it can and the rest
  # are refused, which is the answer they had before this pass could read
  # them — and which `every 1st of June` did not have, the join reaching it
  # and the `every` falling on the floor.
  defp join_day_of_month(tokens, locale) do
    if recurring?(tokens, locale) do
      tokens
    else
      join_positions(tokens, locale)
    end
  end

  defp recurring?(tokens, locale) do
    language = lexicon_locale(locale)

    Enum.any?(tokens, &Lexicon.every?(&1.source, language))
  end

  defp join_positions([], _locale), do: []

  defp join_positions([%Token{} = position | rest], locale) do
    case day_in_period(position, rest, locale) do
      {:ok, dated, remaining} ->
        [dated | join_positions(remaining, locale)]

      :error ->
        [position | join_positions(rest, locale)]
    end
  end

  # `<position> [day] [of the] <period>`, in that order and with every middle
  # piece optional.
  defp day_in_period(%Token{} = position, tokens, locale) do
    with {:ok, day} <- day_of_month(position, locale),
         {:ok, bridge, period, rest} <- split_bridge(tokens),
         {:ok, value} <- period_day(period, day, bridge) do
      source = Enum.map_join([position | bridge] ++ [period], " ", & &1.source)
      dated = Token.new(:temporal, value, source)

      {:ok, Token.covering(dated, [position, period]), rest}
    end
  end

  # The run between the position and the period. The word `day` is CLDR's unit
  # identifier by the time it reaches here, so `Tag`, `jour` and `día` are one
  # token to this and no locale needs a word of its own.
  defp split_bridge(tokens) do
    {day, after_day} = take_day(tokens)
    {noise, rest} = take_noise(after_day, @maximum_bridge_words, [])

    case rest do
      [%Token{} = period | remaining] -> {:ok, day ++ noise, period, remaining}
      _no_period -> :error
    end
  end

  defp take_day([%Token{kind: :unit, value: "day"} = day | rest]) do
    {[day], rest}
  end

  defp take_day(tokens) do
    {[], tokens}
  end

  # A word the pad has no reading for, or the one keyword that is a genitive.
  # Every other keyword carries a role and means something where it stands:
  # `to` bounds a span, `after` and `before` shift a date, `per` divides. One
  # of those stepped over as noise turned `1st to June` into the first of
  # June, which is a confident wrong reading of a line that names two ends.
  defp take_noise([%Token{kind: :word} = token | rest], allowed, taken) when allowed > 0 do
    take_noise(rest, allowed - 1, [token | taken])
  end

  defp take_noise([%Token{kind: :keyword, value: :of} = token | rest], allowed, taken)
       when allowed > 0 do
    take_noise(rest, allowed - 1, [token | taken])
  end

  defp take_noise(tokens, _allowed, taken) do
    {Enum.reverse(taken), tokens}
  end

  # A day written against a month the reader named. Only a day of its own when
  # nothing stands between the two, never the last one: `last of June` is the
  # 30th, where `last June` is the June of last year and `letzten Juni` the
  # same — the preposition is the whole difference, so a bare `last` keeps the
  # reading it has rather than becoming a day. The adjacent form is the only
  # one German and French have for a numbered day, neither writing `of`, so
  # `einundzwanzigster Juni` and `vingt-et-unième juin` reach here or nowhere.
  defp period_day(%Token{kind: :temporal, value: %{month: _month} = fields}, day, bridge)
       when not is_map_key(fields, :day) do
    if day > 0 or match?([_ | _], bridge) do
      {:ok, Map.put(fields, :day, day)}
    else
      :error
    end
  end

  # A period the reader pointed at rather than named — `this month`, `next
  # quarter`, `letztes Jahr` — carries no fields to put a day into, so the
  # period and the day travel together and `LocalizePad.Temporal.resolve/2`
  # counts the day out once it knows which period is meant.
  defp period_day(%Token{kind: :temporal, value: {:deictic, {period, offset}}}, day, [_ | _]) do
    {:ok, {:period_day, {period, offset}, day}}
  end

  # The period named on its own, which is the one the reader is in: the last
  # day of the month is this month's. A position is what tells this apart from
  # a bare noun, which is why `first month` is still prose — nothing stands
  # between the two words there.
  defp period_day(%Token{kind: :unit, value: name}, day, [_ | _]) do
    case Map.fetch(@periods, name) do
      {:ok, period} -> {:ok, {:period_day, {period, 0}, day}}
      :error -> :error
    end
  end

  defp period_day(_token, _day, _bridge) do
    :error
  end

  # The day, however it is spelled.
  #
  # `1st` is an ordinal token by the time this runs, `first` is a word, and
  # `second` is a unit of time — so the surface form is what is read and the
  # lexicon decides, for the same reason `every second week` reads the source
  # rather than the kind.
  #
  defp day_of_month(%Token{kind: :ordinal, value: value}, _locale) do
    day(value)
  end

  defp day_of_month(%Token{kind: kind} = token, locale) when kind in [:word, :unit] do
    case Lexicon.ordinal(String.downcase(token.source), locale) do
      {:ok, value} -> day(value)
      :error -> :error
    end
  end

  defp day_of_month(_token, _locale) do
    :error
  end

  # One to thirty-one, or the last one.
  #
  # The lexicon gives `last` as -1, which is a position counted from the end
  # of the month rather than a day, and `LocalizePad.Temporal.resolve/2`
  # turns it into the day it names once the year is known — February's last
  # day is the 28th in 2027 and the 29th in 2028, so it cannot be settled
  # here. Everything else is no day at all: `32nd of June` and `0th of June`
  # leave their pieces apart, and a month too short for the day it is given —
  # `31st of June` — is refused further down, where the date is built, rather
  # than guessed at here.
  defp day(value) when value in 1..31 or value == -1 do
    {:ok, value}
  end

  defp day(_value) do
    :error
  end

  # `20%` and `20 percent` are one value, not a number beside a symbol.
  defp join_percentages([]), do: []

  defp join_percentages([
         %Token{kind: :number, value: value} = number,
         %Token{kind: :operator, value: :percent} = sign | rest
       ])
       when is_number(value) do
    percentage = Token.covering(Token.new(:percentage, value, "#{value}%"), [number, sign])

    [percentage | join_percentages(rest)]
  end

  # `percent` is itself a CLDR unit, so it reaches here classified as `:unit`
  # rather than `:word`. Both spellings mean the same thing to a reader.
  defp join_percentages([
         %Token{kind: :number, value: value} = number,
         %Token{kind: kind, source: word} = follower | rest
       ])
       when is_number(value) and kind in [:word, :unit] do
    if String.downcase(word) in ~w(percent percentage) do
      spelled = Token.new(:percentage, value, "#{value} #{word}")

      [Token.covering(spelled, [number, follower]) | join_percentages(rest)]
    else
      # Put both tokens back exactly as they were. Rebuilding the follower from
      # its source would lose a unit token's resolved value — `kg` would go
      # back in place of `kilogram`, and the unit would then be unknown.
      [number | join_percentages([follower | rest])]
    end
  end

  defp join_percentages([token | rest]), do: [token | join_percentages(rest)]

  # Money is only money when it is written as such — `$19`, `19 USD`,
  # `USD 19`. A bare number stays a number, which is the whole point of
  # `LocalizePad.Currency`.
  defp join_money([], _locale), do: []

  defp join_money(
         [
           %Token{kind: :word, source: marker} = symbol,
           %Token{kind: :number, value: amount} = number | rest
         ],
         locale
       )
       when is_number(amount) do
    case Currency.resolve(marker, locale) do
      {:ok, code} ->
        money = money_token(code, amount, "#{marker}#{amount}")

        [Token.covering(money, [symbol, number]) | join_money(rest, locale)]

      :error ->
        [symbol | join_money([number | rest], locale)]
    end
  end

  defp join_money(
         [
           %Token{kind: :number, value: amount} = number,
           %Token{kind: :word, source: marker} = code_word | rest
         ],
         locale
       )
       when is_number(amount) do
    case Currency.resolve(marker, locale) do
      {:ok, code} ->
        money = money_token(code, amount, "#{amount} #{marker}")

        [Token.covering(money, [number, code_word]) | join_money(rest, locale)]

      :error ->
        [number | join_money([code_word | rest], locale)]
    end
  end

  defp join_money([token | rest], locale), do: [token | join_money(rest, locale)]

  defp money_token(code, amount, source) do
    Token.new(:money, Money.new(code, to_decimal(amount)), source)
  end

  # Money is decimal all the way down; going through the float would give
  # 19.999999999999996 for amounts a person typed exactly.
  defp to_decimal(amount) when is_integer(amount), do: Decimal.new(amount)
  defp to_decimal(amount) when is_float(amount), do: Decimal.from_float(amount)

  # A currency code with no amount beside it is a conversion *target*:
  # the `EUR` in `10 USD in EUR`. Runs after `join_money/2` so a code that
  # belongs to an amount has already been consumed.
  defp mark_currencies(tokens, locale) do
    Enum.map(tokens, fn
      %Token{kind: :word, source: word} = token ->
        case Currency.resolve(word, locale) do
          {:ok, code} -> Token.covering(Token.new(:currency, code, word), [token])
          :error -> token
        end

      token ->
        token
    end)
  end

  # `2 cups to mL` needs `cups` to be a unit. `hotel * 3 nights` needs `nights`
  # to be prose. Both are a number followed by a word, so position cannot tell
  # them apart the way it separates `in` the keyword from `in` the inch — and
  # the parser's demote-and-retry cannot help either, because `360 nights`
  # succeeds and only a failure triggers a second reading.
  #
  # What does separate them is the rest of the line. Every real use of these
  # words converts something, and every prose use converts nothing, so an
  # everyday word takes its unit reading only where the line is a conversion
  # with a unit in it somewhere.
  #
  # The unit has to be an unambiguous one, which is what keeps `12 items in the
  # basket` prose: `in` is a conversion keyword, but `the basket` is not a unit,
  # so nothing in that line asks for `items` to be one.
  defp promote_everyday(tokens) do
    if converts?(tokens), do: Enum.map(tokens, &promote/1), else: tokens
  end

  defp promote(%Token{kind: :word} = token) do
    case Token.as(token, :unit) do
      {:ok, unit_name} -> %{token | kind: :unit, value: unit_name, alternatives: []}
      :error -> token
    end
  end

  defp promote(token), do: token

  # `local units` is itself a resolved target, so a line asking for it needs no
  # other unit to prove it is a conversion — `2 cups in local units` has none.
  # A bare `to` does need one, which is what keeps `12 items in the basket`
  # prose.
  defp converts?(tokens) do
    Enum.any?(tokens, &(&1.kind == :preference)) or
      (Enum.any?(tokens, &conversion?/1) and Enum.any?(tokens, &(&1.kind == :unit)))
  end

  defp conversion?(%Token{kind: :keyword, value: :to}), do: true
  defp conversion?(_token), do: false

  # `200 EUR in Australian dollars`. CLDR names every currency in every
  # language, so this needs no vocabulary of its own — but currency names are
  # made of ordinary words (`dollar`, `pound`, `real`, `won`), and claiming
  # them wherever they appear would turn prose into money.
  #
  # So a name is only read as one directly after a conversion keyword, which
  # is the one place a currency can be the answer. Longest run first, because
  # `Australian dollars` must beat `dollars`.
  #
  # Every pass before this one has had its say, so part of a name may already
  # be something else: `pounds` a unit, `New Zealand` a zone, `Indian` a
  # calendar. The whole name outranks its parts, so it is matched as text.
  defp mark_currency_names([], _locale), do: []

  defp mark_currency_names([%Token{kind: :keyword, value: :to} = keyword | rest], locale) do
    case longest_currency_name(rest, locale) do
      {:ok, code, source, consumed} ->
        token = Token.covering(Token.new(:currency, code, source), Enum.take(rest, consumed))

        [keyword, token | rest |> Enum.drop(consumed) |> mark_currency_names(locale)]

      :error ->
        rest = or_currency(rest, locale)

        [keyword | mark_currency_names(rest, locale)]
    end
  end

  defp mark_currency_names([token | rest], locale) do
    [token | mark_currency_names(rest, locale)]
  end

  # `pounds` is a weight and a currency, and nothing here says which is meant,
  # so the unit keeps the currency beside it for the evaluator to choose. It is
  # decided by the word written: `lb` is the same unit and never money.
  defp or_currency([%Token{kind: :unit, source: source} = token | rest], locale) do
    case Currency.resolve_name(source, locale) do
      {:ok, code} -> [%{token | alternatives: [currency: code]} | rest]
      :error -> [token | rest]
    end
  end

  defp or_currency(tokens, _locale) do
    tokens
  end

  defp longest_currency_name(tokens, locale) do
    tokens
    |> Token.runs(Currency.maximum_name_length(locale))
    |> Enum.find_value(:error, &currency_named(&1, tokens, locale))
  end

  # One token that already has a reading keeps it. Only a name longer than the
  # token says more than the token does.
  defp currency_named({_source, 1}, [%Token{kind: kind} | _rest], _locale) when kind != :word do
    nil
  end

  defp currency_named({source, count}, _tokens, locale) do
    case Currency.resolve_name(source, locale) do
      {:ok, code} -> {:ok, code, source, count}
      :error -> nil
    end
  end

  # `42 km in local units`. Like a calendar, this only ever names a conversion
  # target, and it carries the locale it was read under: "local" means the
  # locale the sheet is being read in, and the sheet is re-tokenized whenever
  # that changes, so resolving it here rather than at evaluation keeps the
  # answer and the question in step.
  #
  # Runs last, after currencies and calendars, so a word that is genuinely one
  # of those keeps its stronger reading. `local` is not a unit in any locale's
  # vocabulary, but the ordering costs nothing and the alternative is a rule
  # nobody can see.
  defp mark_preferences(tokens, locale) do
    mark_preferences(tokens, locale, lexicon_locale(locale))
  end

  defp mark_preferences(tokens, locale, lexicon, previous \\ nil)

  defp mark_preferences([], _locale, _lexicon, _previous), do: []

  defp mark_preferences(
         [%Token{kind: :word, source: word} = token | rest],
         locale,
         lexicon,
         previous
       ) do
    if Lexicon.preference?(word, lexicon) and target_position?(previous, rest) do
      {covered, rest} = with_usage(token, rest, lexicon)
      usage = usage_of(covered, lexicon)
      source = Enum.map_join(covered, " ", & &1.source)

      [
        Token.covering(Token.new(:preference, {locale, usage}, source), covered)
        | mark_preferences(rest, locale, lexicon, token)
      ]
    else
      [token | mark_preferences(rest, locale, lexicon, token)]
    end
  end

  defp mark_preferences([token | rest], locale, lexicon, _previous) do
    [token | mark_preferences(rest, locale, lexicon, token)]
  end

  # `local` and `preferred` are ordinary words, and claiming them wherever they
  # appear cost real lines: `19 + 22 for the local shop` was refused, and a
  # variable called `local tax` could not be used.
  #
  # A word is the conversion target only where a target belongs — straight
  # after `in`/`to`, or at the very end of the line with the value before it.
  # `local shop` fails both: something follows it, and no conversion introduced
  # it, so it stays the ordinary word it was.
  defp target_position?(%Token{kind: :keyword, value: :to}, _rest), do: true
  defp target_position?(_previous, []), do: true
  defp target_position?(_previous, _rest), do: false

  # A usage word counts only directly after the preference word, which is what
  # lets `height` and `weight` stay ordinary variable names everywhere else.
  defp with_usage(token, [%Token{kind: :word, source: word} = next | rest], lexicon) do
    case Lexicon.usage(word, lexicon) do
      {:ok, _usage} -> {[token, next], rest}
      :error -> {[token], [next | rest]}
    end
  end

  defp with_usage(token, rest, _lexicon), do: {[token], rest}

  defp usage_of([_preference, %Token{source: word}], lexicon) do
    case Lexicon.usage(word, lexicon) do
      {:ok, usage} -> usage
      :error -> :default
    end
  end

  defp usage_of(_covered, _lexicon), do: :default

  defp join_taxes([], _locale), do: []

  defp join_taxes([%Token{kind: :word} | _rest] = tokens, locale) do
    case longest_tax(tokens, locale) do
      {:ok, tax, source, consumed} ->
        token = Token.covering(Token.new(:tax, tax, source), Enum.take(tokens, consumed))

        [token | tokens |> Enum.drop(consumed) |> join_taxes(locale)]

      :error ->
        [hd(tokens) | tokens |> tl() |> join_taxes(locale)]
    end
  end

  defp join_taxes([token | rest], locale), do: [token | join_taxes(rest, locale)]

  # Joined without a space as well as with one, because a script written
  # without word spaces is split by the segmenter and must be put back the way
  # it was typed: `消費税`, not `消費 税`.
  defp longest_tax(tokens, locale) do
    words = tokens |> Enum.take(@maximum_tax_words) |> Enum.take_while(&(&1.kind == :word))
    language = lexicon_locale(locale)

    words
    |> Enum.count()
    |> countdown()
    |> Enum.flat_map(&tax_candidates(words, &1))
    |> Enum.find_value(:error, fn {source, length} ->
      if SalesTax.names_tax?(source, language) do
        {:ok, SalesTax.named(source), source, length}
      end
    end)
  end

  # Each run of words joined both with a space and without one, longest run
  # first: `sales tax` needs the space and `消費税` must not have it.
  defp tax_candidates(words, length) do
    taken = Enum.take(words, length)

    for joiner <- [" ", ""], do: {Enum.map_join(taken, joiner, & &1.source), length}
  end

  defp join_zones([], _locale), do: []

  defp join_zones([%Token{kind: :word} | _rest] = tokens, locale) do
    case longest_zone(tokens, locale) do
      {:ok, zone, source, consumed} ->
        token = Token.covering(Token.new(:zone, zone, source), Enum.take(tokens, consumed))

        [token | tokens |> Enum.drop(consumed) |> join_zones(locale)]

      :error ->
        [hd(tokens) | tokens |> tl() |> join_zones(locale)]
    end
  end

  defp join_zones([token | rest], locale), do: [token | join_zones(rest, locale)]

  defp longest_zone(tokens, locale) do
    words = tokens |> Enum.take(@maximum_zone_words) |> Enum.take_while(&(&1.kind == :word))

    words
    |> Enum.count()
    |> countdown()
    |> Enum.find_value(:error, fn length ->
      source = words |> Enum.take(length) |> Enum.map_join(" ", & &1.source)

      case Zones.resolve(source, locale) do
        {:ok, zone} -> {:ok, zone, source, length}
        :error -> nil
      end
    end)
  end

  defp countdown(0), do: []
  defp countdown(count), do: Enum.to_list(count..1//-1)

  # A locale names a period relative to today in words that are each ordinary
  # on their own — `this` and `month`, `le` and `mois` and `dernier` — so the
  # phrase is rejoined before classification rather than after it. After it,
  # the pieces have already become a word, a unit, a keyword or even a
  # deictic of their own: 今四半期 arrives as 今, which is `now`, beside the
  # unit 四半期, and a pass over tokens would have to take those apart again.
  #
  # Rejoined, the phrase reaches `classify_word/2` as one string and matches
  # the lexicon entry CLDR wrote, with nothing further to do.
  defp join_deictic_phrases([], _locale), do: []

  defp join_deictic_phrases(words, locale) do
    case longest_deictic_phrase(words, locale) do
      {:ok, phrase, consumed} ->
        [phrase | words |> Enum.drop(consumed) |> join_deictic_phrases(locale)]

      :error ->
        [hd(words) | words |> tl() |> join_deictic_phrases(locale)]
    end
  end

  # Only a period is rejoined, never a named day. `yesterday` and 今日 are one
  # word already, and matching them over a run would let any two words that
  # spell one when pushed together — `to` and `day` — become a date.
  defp longest_deictic_phrase(words, locale) do
    run = Enum.take(words, @maximum_deictic_words)
    language = lexicon_locale(locale)

    run
    |> Enum.count()
    |> countdown()
    |> Enum.take_while(&(&1 >= 2))
    |> Enum.flat_map(&deictic_candidates(run, &1))
    |> Enum.find_value(:error, fn {phrase, length} ->
      case Lexicon.deictic(phrase, language) do
        {:ok, {_period, _offset}} -> {:ok, phrase, length}
        _not_a_period -> nil
      end
    end)
  end

  # Joined without a space as well as with one, as a tax name is: 今月 is one
  # word that the segmenter hands back as 今 and 月.
  defp deictic_candidates(words, length) do
    taken = Enum.take(words, length)

    for joiner <- [" ", ""], do: {Enum.map_join(taken, joiner, & &1), length}
  end

  # `scan/2` yields numbers already parsed, and everything else as text runs.
  defp tokenize_element(number, _locale) when is_number(number) do
    [Token.new(:number, number, to_string(number))]
  end

  defp tokenize_element(%Decimal{} = number, _locale) do
    [Token.new(:number, number, Decimal.to_string(number))]
  end

  defp tokenize_element(text, locale) when is_binary(text) do
    text
    |> String.split(@operator_pattern, include_captures: true, trim: true)
    |> Enum.flat_map(&split_words(&1, locale))
    |> join_deictic_phrases(locale)
    |> Enum.map(&classify(&1, locale))
  end

  # An operator match is already a single piece; anything else splits on
  # whitespace into candidate words.
  defp split_words(piece, locale) do
    cond do
      Map.has_key?(@operators, piece) or piece == "->" ->
        [piece]

      language(locale) in @unspaced ->
        piece |> String.split(~r/\s+/, trim: true) |> Enum.flat_map(&segment(&1, locale))

      true ->
        String.split(piece, ~r/\s+/, trim: true)
    end
  end

  # Segmentation for a script written without word spaces.
  #
  # The first attempt here was a greedy longest-match against the vocabulary
  # this program happens to know. It worked for `100キロメートルをマイルで` and
  # was wrong in principle: a word the program had never heard of would be
  # shattered a character at a time, and `Japanese` became eight single letters
  # of which `J` is joule in Unity's abbreviation table.
  #
  # `Unicode.String.split/2` is the real thing — UAX #29 word breaking, with
  # ICU's dictionaries for the scripts that need them. It finds *actual* words
  # rather than familiar ones, so an unrecognised Japanese word becomes one
  # noise token instead of a handful of accidental units, and mixed-script text
  # keeps each run's own boundaries without anything here knowing which script
  # is which.
  defp segment(text, locale) do
    case Unicode.String.split(text, break: :word, locale: language(locale), trim: true) do
      pieces when is_list(pieces) ->
        Enum.flat_map(pieces, &split_compound(&1, locale))

      # The dictionaries are downloaded rather than vendored, so a checkout
      # that has not run `mix unicode.string.download.dictionaries` gets an
      # error here. Falling back to the whole run keeps the line readable as
      # prose rather than failing it.
      _unavailable ->
        [text]
    end
  end

  # Repairs a compound the dictionary keeps whole.
  #
  # `日前` ("days before") is a Japanese word in its own right, and so are
  # `年前`, `日後` and `年後`, so UAX #29 with ICU's Japanese dictionary returns
  # each of them as one piece. That is correct segmentation and the wrong
  # tokens: a notepad reads `3日前` as a quantity and a direction, and one token
  # carrying both is neither, so the line answered `3` — the duration intact
  # and the word that made it a date lost inside a noise token. The other
  # spellings of the same phrase were never glued, since `ヶ月前` and `時間前`
  # are not dictionary words, which is what made the gap look arbitrary.
  #
  # So a piece that is exactly a unit name followed by a direction is split
  # back into the two. Both halves are read from tables already built — CLDR's
  # unit names for this locale, and the lexicon's own roles — so nothing here
  # knows a word of Japanese, and a compound neither table recognises is left
  # as the dictionary returned it.
  #
  # Only reached for a language written without word spaces, because only
  # those are segmented by dictionary at all.
  defp split_compound(piece, locale) do
    if unit?(piece, locale) do
      [piece]
    else
      halves(piece, locale)
    end
  end

  # A piece that already names a unit is never taken apart, however it
  # decomposes. `光年` is a light-year and also `光` and `年`, two units; the whole
  # is what the reader wrote.
  defp halves(piece, locale) do
    graphemes = String.graphemes(piece)

    Enum.find_value(1..(length(graphemes) - 1)//1, [piece], &compound(graphemes, locale, &1))
  end

  defp compound(graphemes, locale, at) do
    {left, right} = Enum.split(graphemes, at)
    name = Enum.join(left)
    direction = Enum.join(right)

    if unit?(name, locale) and direction?(direction, locale) do
      [name, direction]
    end
  end

  defp unit?(word, locale) do
    match?({:ok, _identifier}, resolve_unit(word, locale))
  end

  # The roles that can be glued to the end of a unit name, because they follow
  # their operand rather than introduce one. A particle such as `の` or `は`
  # opens the phrase after the unit and is no part of the word before it, so
  # splitting on one would invent a boundary rather than restore it.
  defp direction?(word, locale) do
    case Lexicon.role(word, lexicon_locale(locale)) do
      {:ok, role} -> role in [:before, :after]
      :error -> false
    end
  end

  # "->" is spelled as an operator but means conversion, so it is classified
  # straight to the `:to` role rather than round-tripping through the lexicon.
  defp classify("->", _locale) do
    Token.new(:keyword, :to, "->")
  end

  defp classify(word, locale) do
    case Map.fetch(@operators, word) do
      {:ok, operator} -> Token.new(:operator, operator, word)
      :error -> classify_word(word, locale)
    end
  end

  # A word may be a keyword, a unit, both, or neither. Both readings are kept
  # when they exist — `in` is the conversion keyword and also `inch`.
  defp classify_word(word, locale) do
    case Lexicon.deictic(word, lexicon_locale(locale)) do
      {:ok, moment} -> Token.new(:temporal, {:deictic, moment}, word)
      :error -> classify_ordinary_word(word, locale)
    end
  end

  defp classify_ordinary_word(word, locale) do
    keyword = Lexicon.role(word, lexicon_locale(locale))
    unit = resolve_unit(word, locale)

    case {keyword, unit} do
      {{:ok, role}, {:ok, unit_name}} ->
        Token.new(:keyword, role, word, unit: unit_name)

      {{:ok, role}, _} ->
        Token.new(:keyword, role, word)

      # An everyday word keeps both readings and starts as prose. The line
      # decides which one wins — see `promote_everyday/2`.
      {:error, {:ok, unit_name}} ->
        if Units.everyday?(word) and language(locale) == "en" do
          Token.new(:word, word, word, unit: unit_name)
        else
          Token.new(:unit, unit_name, word)
        end

      {:error, _} ->
        Token.new(:word, word, word)
    end
  end

  # Unity 1.1 derives plurals from the CLDR unit list, so `months`, `weeks` and
  # the rest resolve on their own. The table of hand-listed calendar plurals
  # that used to sit here is gone with them.
  defp resolve_unit(word, locale) do
    case aliased_unit(word) do
      {:ok, unit} -> {:ok, local_unit(unit, locale)}
      {:error, _reason} -> localized_unit(word, locale)
    end
  end

  defp aliased_unit(word) do
    # Unity's table is case-sensitive, and German capitalises its nouns —
    # "Kilometer" is the identifier `kilometer` but for one letter.
    with {:error, _reason} <- Unity.Aliases.resolve(word) do
      Unity.Aliases.resolve(String.downcase(word))
    end
  end

  # Unity's gallon is American, whoever is writing, and so are its `gal`, `pt`
  # and `qt`. English is where the word alone does not say which is meant.
  defp local_unit(unit, locale) do
    if language(locale) == "en" do
      Almanac.Units.local(unit, locale)
    else
      unit
    end
  end

  # The CLDR display-name index is what gives a German sheet `Wochen`. It is
  # *not* consulted for English, because Unity's alias table already is the
  # English vocabulary and is deliberately narrower than CLDR: it omits
  # `nights` so that `3 nights` stays prose, and re-adding it here would undo
  # that on every English sheet.
  defp localized_unit(word, locale) do
    if language(locale) == "en" do
      :error
    else
      Almanac.Units.resolve(word, locale)
    end
  end

  # A sheet arrives holding a resolved tag, so the common case is a field read.
  # Both of these are called per word, and re-validating a tag that is already
  # a tag put a CLDR lookup in the middle of the tokenizer's inner loop.
  defp language(%Localize.LanguageTag{language: language}), do: to_string(language)

  defp language(locale) do
    case Localize.validate_locale(locale) do
      {:ok, tag} -> to_string(tag.language)
      _other -> "en"
    end
  end

  # The lexicon is keyed by language, and `Localize` is deliberately permissive
  # about locales it holds no data for — a request for `pt-BR` resolves to a
  # tag whose `:cldr_locale_id` is a locale we do have. Follow that resolution
  # so the operator vocabulary matches the data the rest of the line uses.
  defp lexicon_locale(%Localize.LanguageTag{} = tag), do: tag

  defp lexicon_locale(locale) do
    case Localize.validate_locale(locale) do
      {:ok, tag} -> tag
      _other -> :en
    end
  end
end
