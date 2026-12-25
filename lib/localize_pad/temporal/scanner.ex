defmodule LocalizePad.Temporal.Scanner do
  @moduledoc """
  Finds date and time spans in a line before the number scanner sees it.

  ## Why this runs first, on raw text

  `Calendrical.parse/2` is whole-string anchored, so it cannot be handed a
  whole notepad line. It has to be offered *candidate windows* — runs of
  consecutive words — and asked whether each one is a date.

  Those windows are cut from the original text rather than reassembled from
  tokens, because a token cannot reproduce the text it came from: the number
  scanner turns `02` into `2`, and `12/02/1988` rebuilt from tokens is
  `12/2/1988`. That happens to still parse, but only by luck, and the luck runs
  out for zero-padded times and two-digit years.

  ## The shape filter is the whole safety mechanism

  `Calendrical.parse("2026", as: :map)` succeeds — it is a year. So does
  `parse("11")`. If every window were offered to the parser, `2026 + 1` would
  become a date plus one and `100/5` would become the first of May.

  So a window is only offered when it *looks* temporal: a clock colon, an
  am/pm marker, a month or weekday name, a digit-separator-digit date shape, or
  a quarter or week designator. A bare run of digits is a number, always. This
  is deliberately conservative — a missed date shows up as arithmetic that
  still works, whereas a false date silently changes an answer.

  ## Longest match wins

  Windows are tried longest-first from each position, so `Saturday, May 16,
  2026` is one date rather than a weekday followed by a different date.

  """

  alias Calendrical.Japanese
  alias LocalizePad.Almanac.{CalendarNames, HourMarkers}
  alias LocalizePad.Lexicon
  alias LocalizePad.Temporal.{TimeRange, Zones}

  # Longest candidate window, in words. The binding case is Spanish:
  # `3 de julio de 2026` is five, where English `Saturday, May 16, 2026` is
  # four. It was six, which cost a wasted failed parse per starting position
  # for no locale's benefit — and a failed parse is the expensive one.
  #
  # Do not raise this without a date phrase that needs it. Every extra word is
  # another parse attempt at every starting position in every line.
  @maximum_window 5

  # The most words that finish a time: `Uhr abends`.
  @time_words 2

  @clock_time ~r/\d\s*:\s*\d/u
  @day_period ~r/\d\s*[ap](m|\.\s?m\.)(?!\p{L})/iu
  @quarter ~r/\bq[1-4]\b/iu

  # An hour standing immediately before the locale's word for one, which is
  # what makes `18 Uhr` a time and a bare `Uhr` nothing at all.
  @hour_before ~r/\p{Nd}\s*$/u

  # A separated date needs *two* separators, not one. A single one is
  # indistinguishable from ordinary arithmetic: `9.8` is a decimal in English
  # and `100/5` is a division, yet both would satisfy digit-separator-digit and
  # both parse as dates if offered. Requiring three number groups admits
  # `12/02/1988`, `16.05.2026` and `2026-06-15` while leaving decimals and
  # divisions alone.
  #
  # The cost is that a year-less numeric date — `3/4` — is not recognised.
  # That is the right trade: it is genuinely ambiguous with division, and
  # writing `3 April` costs the user nothing.
  @date_separated ~r/\d+\s*[\/.\-]\s*\d+\s*[\/.\-]\s*\d+/u

  # CJK dates *mark* their fields rather than separating them: 年 is "year",
  # 月 "month", 日 "day". Unlike `.` and `/` those characters are not also
  # arithmetic, so one is already unambiguous and the two-separator rule above
  # would reject good input for a danger that does not exist here. `7月3日` is
  # a date and there is nothing else it could be.
  #
  # Calendrical parses these; this filter is only what decides whether to hand
  # it the string. Leaving them out was why a Japanese sheet could not answer
  # a question about a Japanese date.
  @date_cjk ~r/\d+\s*[年月日]/u
  # An era-marked year: Han characters immediately before `年`, as in
  # `令和8年`. CLDR knows all 236 Japanese era names and this deliberately does
  # not enumerate them — the question is only whether to *offer* the string to
  # a calendar that knows eras, and Calendrical refusing it is a cheaper and
  # more accurate answer than a regex of every era since 645 AD.
  @era_year ~r/\p{Han}+\s*\d+\s*年/u

  # A digit, a quarter marker, or Han — the last because a CJK date may open
  # with its era name.
  @starts_date ~r/^(\p{Nd}|[qQ][1-4]\b|\p{Han})/u
  # `June 12, 2026 + 3 weeks` is a date and then some arithmetic, never one
  # span, so the windows that reach across the `+` cannot be dates and need not
  # be parsed to find that out. Spaces are required around the operator, which
  # is what keeps `2026-06-15` and `12/02/1988` intact.
  @operator_between ~r/\s[-+*\/×÷]\s/u

  # The characters of a language written without spaces, for a character class.
  # The punctuation is named because the regular expression engine of OTP 28
  # counts it as Han and the one before it does not.
  @cjk "\\p{Han}\\p{Hiragana}\\p{Katakana}、。，；「」『』〜～・"

  # A full CJK date, longest form first. Used to carve candidates out of an
  # unspaced run; the shape filter above decides whether one is worth parsing.
  #
  # The candidate begins at a digit, never at the era name before it. A
  # `\p{Han}{1,4}` prefix looks right for `令和8年7月3日` and is wrong in every
  # other line, because nothing in the shape of a kanji distinguishes an era
  # name from the end of the word before: `東京 2026年6月21日` carved
  # `東京 2026年6月21日`, and `日の出2026年6月21日` carved `出2026年6月21日`,
  # both of them spans that begin mid-word and that no calendar can parse.
  #
  # An era date loses nothing by it. The candidate is `8年7月3日`, `令和` is
  # left as the word before it, and `claim/4` widens the window back across
  # the two — which is how the era reaches `parse_era/3` at all.
  #
  # A time is carved out as well, since `18時に` is otherwise one word that no
  # parser reads, and the line answered 18. `3時間` is three hours, and `18時半`
  # is half past, which would lose its half.
  @date_cjk_span ~r/\d+\s*年\s*\d+\s*月\s*\d+\s*日|\d+\s*月\s*\d+\s*日|(?:午[前後]\s*)?\d+\s*時(?:\s*\d+\s*分)?(?![\d間半])|(?<=[#{@cjk}])\d+:\d+|\d+:\d+(?=[#{@cjk}])/u

  # A bracket, or the comma of `9:00,17:00`. One with a space after it may be
  # part of a date, `June 15, 2026`.
  @breaks ~r/[()（）]|(?<=:\d\d),(?=\d{1,2}:\d)/u

  # What a word may open or close with and still begin or end a date: a quote,
  # a square bracket, or the punctuation of the sentence it is in.
  @opening ~r/^["'“”‘’«„\[{¿¡]+/u
  @closing ~r/["'“”‘’»\]},;:!?…]+$/u

  # An abbreviation at the end of a time, `18 Uhr EST`.
  @closing_abbreviation ~r/[A-Z]{2,5}$/

  @type segment :: {:text, String.t()} | {:temporal, map(), String.t()}

  @doc """
  Splits a line into ordinary text and recognised temporal spans.

  ### Arguments

  * `text` - the line to scan.

  * `options` - a keyword list of options.

  ### Options

  * `:locale` - the locale whose date patterns and month names apply. Defaults
    to `Localize.get_locale/0`.

  ### Returns

  * A list of segments in source order. `{:text, string}` is everything the
    scanner did not claim; `{:temporal, fields, source}` is a recognised span,
    where `fields` is the partial field map from `Calendrical.parse/2` — it may
    carry only a month and day, or only an hour.

  ### Examples

      iex> LocalizePad.Temporal.Scanner.scan("2 + 2", locale: :en)
      [{:text, "2 + 2"}]

      iex> [{:temporal, fields, "10 June"}] =
      ...>   LocalizePad.Temporal.Scanner.scan("10 June", locale: :en)
      iex> {fields[:month], fields[:day]}
      {6, 10}

  """
  @spec scan(String.t(), keyword()) :: [segment()]
  def scan(text, options \\ []) when is_binary(text) do
    locale = Keyword.get_lazy(options, :locale, &Localize.get_locale/0)

    ranges = TimeRange.find(text, locale)

    text
    |> stretches(ranges)
    |> Enum.flat_map(&claim(text, words_in(text, &1, locale), locale, []))
    |> Enum.map(&turn(&1, ranges.turned))
    |> Enum.concat(ranges.hours)
    |> Enum.sort_by(fn {:temporal, _fields, _source, start, _finish} -> start end)
    |> merge_text(text)
  end

  # No date or time reaches across what joins a range, an hour the range has
  # read already, or a bracket, so the text on either side of each is read on
  # its own.
  defp stretches(text, ranges) do
    hours =
      Enum.map(ranges.hours, fn {:temporal, _fields, _source, start, finish} ->
        {start, finish - start}
      end)

    breaks =
      @breaks
      |> Regex.scan(text, return: :index)
      |> Enum.map(fn [span] -> span end)

    [ranges.between, hours, breaks]
    |> Enum.concat()
    |> Enum.sort()
    |> gaps(byte_size(text))
  end

  # `2:30` is half past two in the afternoon in `2:30-5pm`.
  defp turn({:temporal, %{hour: _hour} = fields, source, start, finish} = claim, turned) do
    case Enum.find(turned, fn {position, _hour} -> position in start..(finish - 1)//1 end) do
      {_position, hour} -> {:temporal, %{fields | hour: hour}, source, start, finish}
      nil -> claim
    end
  end

  defp turn(claim, _turned) do
    claim
  end

  defp words_in(text, {start, length}, locale) do
    text
    |> binary_part(start, length)
    |> word_spans(locale)
    |> Enum.map(fn {offset, size} -> {start + offset, size} end)
  end

  # Walk the word list, trying the longest temporal window at each position.
  defp claim(_text, [], _locale, claimed), do: Enum.reverse(claimed)

  defp claim(text, [{start, _length} | later_words] = words, locale, claimed) do
    case longest_match(text, words, locale) do
      {:ok, fields, source, consumed} ->
        finish = start + byte_size(source)

        claim(text, Enum.drop(words, consumed), locale, [
          {:temporal, fields, source, start, finish} | claimed
        ])

      :error ->
        claim(text, later_words, locale, claimed)
    end
  end

  defp longest_match(text, words, locale) do
    available = min(@maximum_window, length(words))

    if starts_temporal?(window_source(text, words, 1), locale) do
      text
      |> widest_match(words, locale, available)
      |> whole_time(text, words, locale)
    else
      :error
    end
  end

  # `June 15, 2026 at 6 PM` is six words, and the first five are a date and
  # time too: six in the morning. So a match that fills the window and ends in
  # a time is tried again with the words after it, as few of them as could
  # finish the time. A word taken for a time zone is not the end of a time.
  defp whole_time(
         {:ok, %{hour: _hour} = fields, _source, @maximum_window} = match,
         text,
         words,
         locale
       ) do
    available = min(@maximum_window + @time_words, length(words))

    available..(@maximum_window + 1)//-1
    |> Enum.find_value(match, fn window ->
      text
      |> window_match(words, locale, window)
      |> same_zone(fields)
    end)
  end

  defp whole_time(match, _text, _words, _locale) do
    match
  end

  defp same_zone({:ok, %{hour: _hour} = longer, _source, _window} = match, fields) do
    if longer[:time_zone] == fields[:time_zone] do
      match
    end
  end

  defp same_zone(_no_match, _fields) do
    nil
  end

  # A date may *contain* a month name without beginning with one, and the shape
  # filter alone cannot tell the difference: in `what day of the week is
  # January 24, 1984`, the windows starting at `what`, `day`, `of`, `the`, `is`
  # all reach far enough to include `January` and all pass. Each then costs a
  # failed parse, and a failed parse is twenty times more expensive than a
  # successful one — Calendrical tries date, time, datetime and interval before
  # giving up, and builds a report of all four.
  #
  # So a window must *start* with something that can start a date. That is a
  # real rule and not only an optimisation: no date begins with `the`. It turns
  # an O(words²) parse count into one cheap test per starting position, and cut
  # this example sheet from six seconds to well under one.
  defp starts_temporal?(source, locale) do
    first = source |> String.trim_leading() |> String.split(~r/\s/u, parts: 2) |> hd()

    Regex.match?(@starts_date, first) or CalendarNames.in?(first, locale)
  end

  defp widest_match(text, words, locale, available) do
    available..1//-1
    |> Enum.find_value(:error, &window_match(text, words, locale, &1))
  end

  defp window_match(text, words, locale, window) do
    text
    |> window_source(words, window)
    |> without_punctuation()
    |> Enum.find_value(&source_match(&1, locale, window))
  end

  # `at 5pm. Call Bob` ends a sentence where `5 p.m.` ends an abbreviation, so
  # a full stop is first read as part of the time and then left off it.
  defp without_punctuation(source) do
    source = close(source)

    if String.ends_with?(source, ".") do
      [source, source |> String.trim_trailing(".") |> close()]
    else
      [source]
    end
  end

  # `2026-06-15T18:00[Europe/Paris]` closes a bracket of its own.
  defp close(source) do
    if String.contains?(source, "[") do
      source
    else
      Regex.replace(@closing, source, "")
    end
  end

  defp source_match(source, locale, window) do
    if not spans_an_operator?(source) and temporal_shape?(source, locale) do
      source
      |> parse(locale)
      |> abbreviated_zone(source, locale)
      |> window_fields(source, window)
    end
  end

  defp window_fields({:ok, fields}, source, window) when is_map(fields) do
    {:ok, fields, source, window}
  end

  defp window_fields(_parsed, _source, _window) do
    nil
  end

  # The parser reads `EST` on a German sheet as Panama. An abbreviation is read
  # here as it is everywhere else on the sheet, which `Zones` decides.
  defp abbreviated_zone({:ok, %{time_zone: _zone} = fields} = parsed, source, locale) do
    case Regex.run(@closing_abbreviation, source) do
      [abbreviation] -> named_zone(Zones.resolve(abbreviation, locale), fields)
      nil -> parsed
    end
  end

  defp abbreviated_zone(parsed, _source, _locale) do
    parsed
  end

  defp named_zone({:ok, %Zones{name: zone}}, fields) do
    {:ok, %{fields | time_zone: zone}}
  end

  defp named_zone(:error, fields) do
    {:ok, fields}
  end

  defp window_source(text, words, window) do
    [{start, _length} | _rest] = words
    {last_start, last_length} = Enum.at(words, window - 1)

    binary_part(text, start, last_start + last_length - start)
  end

  # `as: :map` is what makes a partial date usable — `May 5` has no year, and
  # deciding which year it means is a policy question for the evaluator, not
  # something to have guessed here.
  defp parse(source, locale) do
    case Calendrical.parse(source, locale: locale, as: :map) do
      {:ok, fields} -> {:ok, fields}
      {:error, reason} -> parse_era(source, locale, reason)
    end
  rescue
    # The parser is not supposed to raise, but this sits on the render path of
    # a live document and a malformed span must never take a sheet down.
    _exception -> :error
  end

  # `令和8年7月3日` is Reiwa 8, and the Gregorian calendar has no idea what that
  # means — so the first attempt fails and this offers it to the calendar that
  # does. Gated on the era shape rather than tried for everything: a second
  # parse of every failed window would widen the net that the shape filter
  # exists to keep narrow.
  #
  # The calendar is the module, not CLDR's `:japanese` calendar type. The type
  # was what this asked for until 2026-12-14, and `Localize` answered every
  # such call with `UnknownCalendarError`, so no era date had ever parsed: the
  # second attempt failed as surely as the first and `令和8年7月3日` reached the
  # reader as the number 8.
  defp parse_era(source, locale, reason) do
    if Regex.match?(@era_year, source) do
      case Calendrical.parse(source, locale: locale, calendar: Japanese, as: :map) do
        {:ok, fields} -> {:ok, fields}
        _still_not_a_date -> {:error, reason}
      end
    else
      {:error, reason}
    end
  end

  defp spans_an_operator?(source), do: Regex.match?(@operator_between, source)

  # A window is only worth offering to the parser if it looks like a date or a
  # time. See the moduledoc: this filter is what stops `2026 + 1` becoming a
  # date, and it errs towards refusing.
  defp temporal_shape?(source, locale) do
    Regex.match?(@clock_time, source) or
      Regex.match?(@day_period, source) or
      Regex.match?(@date_separated, source) or
      Regex.match?(@date_cjk, source) or
      Regex.match?(@quarter, source) or
      names_an_hour?(source, locale) or
      CalendarNames.in?(source, locale)
  end

  # An hour written the locale's own way: German `18 Uhr`, Japanese `18時`.
  #
  # `18:00` and `6 PM` are shapes the patterns above already know, so this
  # reaches only the forms that spell the hour out, and those were read as the
  # plain number — `18 Uhr` answered 18 and `午後6時` answered 6, which is a
  # wrong answer rather than a refusal.
  #
  # The word comes from CLDR's own hour patterns, per locale, so no locale's
  # vocabulary is written here. `Calendrical.parse/2` reads every form this
  # offers it, including the day period in `午後6時`; the gate was the whole
  # defect.
  defp names_an_hour?(source, locale) do
    locale
    |> HourMarkers.words()
    |> Enum.any?(&hour_before?(source, &1))
  end

  defp hour_before?(source, marker) do
    case String.split(source, marker, parts: 2) do
      [preceding, _rest] -> Regex.match?(@hour_before, preceding)
      _absent -> false
    end
  end

  # Rebuild the segment list, filling the gaps between claimed spans with the
  # original text so nothing is lost or reordered.
  defp merge_text(claims, text) do
    {segments, position} =
      Enum.reduce(claims, {[], 0}, fn {:temporal, fields, source, start, finish},
                                      {acc, position} ->
        acc = prepend_text(acc, binary_part(text, position, start - position))
        {[{:temporal, fields, source} | acc], finish}
      end)

    segments
    |> prepend_text(binary_part(text, position, byte_size(text) - position))
    |> Enum.reverse()
  end

  defp prepend_text(segments, ""), do: segments
  defp prepend_text(segments, text), do: [{:text, text} | segments]

  # Byte offsets and lengths of each candidate window.
  #
  # Whitespace-delimited words, which is the whole story for a language that
  # writes spaces — and none of it for one that does not. `2026年7月3日は平日`
  # arrives as a single "word", and Calendrical cannot parse that because it is
  # a date *and a question*. So CJK dates are carved out as candidates of their
  # own first, and the text around them is split normally.
  #
  # This is the piece that was missing. Calendrical parses `2026年7月3日`
  # perfectly well; it was never being handed it.
  #
  # A word with an elided "of" joined to it, `d'août`, starts after the elision,
  # which is left in the text around the date.
  defp word_spans(text, locale) do
    dates =
      @date_cjk_span
      |> Regex.scan(text, return: :index)
      |> Enum.map(fn [span] -> span end)

    dates
    |> gaps(byte_size(text))
    |> Enum.flat_map(&whitespace_spans(text, &1))
    |> Enum.map(&after_elision(text, &1, locale))
    |> Enum.concat(dates)
    |> Enum.sort_by(fn {start, _length} -> start end)
  end

  defp after_elision(text, {start, length}, locale) do
    {elided, _rest} =
      text
      |> binary_part(start, length)
      |> Lexicon.split_elision(locale)

    {start + byte_size(elided), length - byte_size(elided)}
  end

  # The stretches between the carved-out dates, including before the first and
  # after the last.
  defp gaps(dates, size) do
    {gaps, position} =
      Enum.reduce(dates, {[], 0}, fn {start, length}, {acc, position} ->
        {[{position, start - position} | acc], start + length}
      end)

    Enum.reverse([{position, size - position} | gaps])
  end

  defp whitespace_spans(text, {start, length}) when length > 0 do
    ~r/\S+/u
    |> Regex.scan(binary_part(text, start, length), return: :index)
    |> Enum.map(fn [{offset, size}] -> after_opening(text, {start + offset, size}) end)
  end

  defp whitespace_spans(_text, _empty), do: []

  defp after_opening(text, {start, length} = span) do
    case Regex.run(@opening, binary_part(text, start, length), return: :index) do
      [{0, opening}] when opening < length -> {start + opening, length - opening}
      _no_opening -> span
    end
  end
end
