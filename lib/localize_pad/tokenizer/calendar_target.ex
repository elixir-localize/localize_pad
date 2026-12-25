defmodule LocalizePad.Tokenizer.CalendarTarget do
  @moduledoc false

  # Finds the calendar a line asks for its date in, `June 21, 2026 in Hebrew`
  # or `21. Juni 2026 im jüdischen Kalender`, and leaves a conversion keyword
  # and the calendar where the words were.
  #
  # The names of calendars are mostly ordinary words, `Japanese` and `chinois`
  # among them, so one is read only where a calendar can be asked for:
  #
  # * After a conversion word, `in Hebrew`, with or without an article.
  #
  # * After a date, or after words such as `im`, `au` and `al`, when the name
  #   has the word for calendar in it. `20 EUR au chinois` is a restaurant.
  #
  # And only when what stands before it can be a date. `200 EUR in Persian
  # rugs` is money.

  alias LocalizePad.Almanac.Calendars
  alias LocalizePad.{Lexicon, Locales, Token}

  @quantities [:number, :money, :percentage, :currency, :unit]

  @date_units ~w(day week month quarter year decade century)

  @doc false
  @spec mark([Token.t()], Locales.locale(), Locales.locale()) :: [Token.t()]
  def mark(tokens, locale, lexicon) do
    mark(tokens, [], locale, Lexicon.calendar_openings(lexicon))
  end

  # `seen` is what stands before, nearest first.
  defp mark([], seen, _locale, _openings) do
    Enum.reverse(seen)
  end

  defp mark([token | rest] = tokens, seen, locale, openings) do
    case target(tokens, seen, locale, openings) do
      {:ok, target, rest} -> mark(rest, Enum.reverse(target, seen), locale, openings)
      :error -> mark(rest, [token | seen], locale, openings)
    end
  end

  defp target(tokens, seen, locale, openings) do
    if dateable?(seen) do
      tokens
      |> opened(seen, openings)
      |> Enum.find_value(:error, &named(&1, tokens, locale))
    else
      :error
    end
  end

  # How many tokens may open a target here, and what kind of opening they are.
  # `in the` is tried before `in`.
  defp opened([token | _rest] = tokens, seen, openings) do
    kind = opening_kind(token)
    words = Enum.map(tokens, &String.downcase(&1.source))
    phrase = Enum.find(openings, &List.starts_with?(words, &1))

    phrase_opening(phrase, kind) ++ keyword_opening(kind) ++ date_opening(seen)
  end

  defp opening_kind(%Token{kind: :keyword, value: :to}) do
    :conversion
  end

  # An arrow asks for a conversion in any language, though only Japanese has it
  # as a conversion word.
  defp opening_kind(%Token{source: "→"}) do
    :conversion
  end

  defp opening_kind(_token) do
    :preposition
  end

  defp phrase_opening(nil, _kind) do
    []
  end

  defp phrase_opening(phrase, kind) do
    [{length(phrase), kind}]
  end

  defp keyword_opening(:conversion) do
    [{1, :conversion}]
  end

  defp keyword_opening(:preposition) do
    []
  end

  defp date_opening([%Token{kind: :temporal} | _seen]) do
    [{0, :date}]
  end

  defp date_opening(_seen) do
    []
  end

  defp named({count, kind}, tokens, locale) do
    {opening, tokens} = Enum.split(tokens, count)

    tokens
    |> Token.runs(Calendars.maximum_length(locale))
    |> Enum.find_value(&target_named(&1, opening, kind, tokens, locale))
  end

  defp target_named({source, count}, opening, kind, tokens, locale) do
    case Calendars.resolve(source, locale) do
      {:ok, {calendar, form}} ->
        {covered, rest} = Enum.split(tokens, count)
        token = Token.covering(Token.new(:calendar, calendar, source), covered)

        written(kind, form, opening, token, rest)

      :error ->
        nil
    end
  end

  # `in Chinese yuan` is a currency, whatever language it is written in.
  defp written(_kind, :short, _opening, _token, [%Token{kind: kind} | _rest])
       when kind in [:currency, :unit] do
    nil
  end

  # Nothing in `June 21, 2026 Hebrew` asks for a conversion, and the date it
  # names is no answer to it either, so the calendar stands alone and the line
  # is refused.
  defp written(:date, :short, _opening, token, []) do
    {:ok, [token], []}
  end

  defp written(kind, form, opening, token, rest) when form == :full or kind == :conversion do
    {:ok, [conversion(opening), token], rest}
  end

  defp written(_kind, _form, _opening, _token, _rest) do
    nil
  end

  defp conversion(opening) do
    Token.covering(Token.new(:keyword, :to, source(opening)), opening)
  end

  defp source(opening) do
    Enum.map_join(opening, " ", & &1.source)
  end

  defp dateable?([]) do
    false
  end

  defp dateable?([%Token{} = previous | _earlier] = seen) do
    cond do
      Enum.any?(seen, &(&1.kind == :temporal)) -> true
      previous.kind == :unit and previous.value in @date_units -> Enum.any?(seen, &named?/1)
      true -> previous.kind not in @quantities
    end
  end

  # `launch + 3 weeks` may be a date, where `3 weeks` is not.
  defp named?(%Token{kind: kind}) do
    kind in [:word, :line_ref]
  end
end
