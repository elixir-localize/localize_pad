defmodule LocalizePad.Tokenizer.TimeOfDay do
  @moduledoc false

  # Reads the word that says when, `um 18 Uhr` or `tomorrow at 6 PM`.
  #
  # The scanner reads `June 15 at 6 PM` as one date, but only where the parser
  # knows the whole phrase. It does not know `morgen`, which is the lexicon's,
  # nor `um 18 Uhr` after a date. So a date and the time that follows it, with
  # that word, a comma or nothing between them, are joined here.
  #
  # German's word is also what people type for `µm`, so `um` is a unit only
  # after a number or where one is asked for: `5 um`, `10 mm in um`.

  alias LocalizePad.{Lexicon, Locales, Token}

  @days [:today, :tomorrow, :yesterday, :day_after_tomorrow, :day_before_yesterday]

  @date_fields [:year, :quarter, :month, :week, :day, :day_of_week]

  @doc false
  @spec join([Token.t()], Locales.locale()) :: [Token.t()]
  def join(tokens, lexicon) do
    phrases = Lexicon.at(lexicon)

    tokens
    |> words(nil, List.flatten(phrases))
    |> join_times(phrases)
  end

  defp words([], _previous, _at) do
    []
  end

  defp words([%Token{kind: :unit} = token | rest], previous, at) do
    if String.downcase(token.source) in at and not measured?(previous, rest) do
      [%{token | kind: :word, value: token.source} | words(rest, token, at)]
    else
      [token | words(rest, token, at)]
    end
  end

  defp words([token | rest], _previous, at) do
    [token | words(rest, token, at)]
  end

  # `Tisch für 5 um 18 Uhr` is a table for five, so what follows is asked first.
  defp measured?(previous, [next | _rest]) do
    not time?(next) and measured?(previous)
  end

  defp measured?(previous, []) do
    measured?(previous)
  end

  defp measured?(%Token{kind: kind, source: source}) do
    kind in [:number, :keyword, :operator] or source == ")"
  end

  defp measured?(nil) do
    false
  end

  defp join_times([], _phrases) do
    []
  end

  defp join_times([token | rest], phrases) do
    case time_after(token, rest, phrases) do
      {:ok, count} ->
        {covered, rest} = Enum.split(rest, count)

        [joined(token, covered) | join_times(rest, phrases)]

      :error ->
        [token | join_times(rest, phrases)]
    end
  end

  # How many tokens it takes to reach the end of the time a day is given.
  defp time_after(token, rest, phrases) do
    if day?(token) do
      Enum.find_value([[], [","] | phrases], :error, &time_after_phrase(rest, &1))
    else
      :error
    end
  end

  defp time_after_phrase(tokens, phrase) do
    {opening, rest} = Enum.split(tokens, length(phrase))
    written = Enum.map(opening, &String.downcase(&1.source))

    if written == phrase and match?([_ | _], rest) and time?(hd(rest)) do
      {:ok, length(phrase) + 1}
    end
  end

  # A date in full is a map of fields as a time is, so the two make one map,
  # which is what the parser gives for a phrase it reads whole. A day named
  # from today has no fields until the line is worked out.
  defp joined(%Token{value: day} = token, covered) do
    %Token{value: time} = List.last(covered)
    all = [token | covered]

    :temporal
    |> Token.new(at(day, time), Enum.map_join(all, " ", & &1.source))
    |> Token.covering(all)
  end

  defp at(day, time) when is_map(day) do
    Map.merge(day, time)
  end

  defp at(day, time) do
    {:at, day, time}
  end

  defp day?(%Token{kind: :temporal, value: {:deictic, moment}}) do
    moment in @days
  end

  defp day?(%Token{kind: :temporal, value: {:period_day, _period, _day}}) do
    true
  end

  defp day?(%Token{kind: :temporal, value: %{day: _day} = fields}) do
    not is_map_key(fields, :hour)
  end

  defp day?(_token) do
    false
  end

  defp time?(%Token{kind: :temporal, value: %{hour: _hour} = fields}) do
    not Enum.any?(@date_fields, &is_map_key(fields, &1))
  end

  defp time?(_token) do
    false
  end
end
