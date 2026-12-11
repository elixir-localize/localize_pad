defmodule LocalizePad.Temporal.Relative do
  @moduledoc """
  A duration counted from today: `in 3 days`, `3 weeks ago`, `vor 2 Monaten`,
  `dans 3 jours`, `hace 2 meses`.

  ## Why this is not `3 weeks after March 14`

  That phrase names both ends — a duration and the date it is counted from —
  so the parser folds it as an ordinary infix operator and always has. These
  phrases name one end only, because the other is today and nobody writes
  today down. The word saying which side of today it falls on sits *before*
  the duration or *after* it rather than between two operands, so an infix
  parser has nothing to fold and steps over the word as noise. That is how
  `vor 3 Tagen` came to answer "3 Tage": the duration survived and the word
  that made it a date did not.

  ## What decides it is a date rather than a quantity

  The unit, and only the unit. `in 3 days` is a date and `in 3 metres` is a
  conversion somebody has written backwards, and the two are identical in
  every other respect — the same three tokens, the same roles. So a duration
  is counted from today when its unit measures time, and left alone when it
  measures anything else.

  """

  alias LocalizePad.Lexicon
  alias LocalizePad.Token

  # Units that can be counted from today. A length or a mass in the same shape
  # is a conversion, not a date.
  @time_units ~w(second minute hour day week month quarter year decade century)

  # The longest such phrase in any locale this app speaks: French writes the
  # past as `il y a`.
  @maximum_words 3

  @doc """
  Reads a duration counted from today.

  ### Arguments

  * `tokens` - the line's tokens.

  * `options` - the parse options. Only `:locale` is read, and it defaults to
    `:en`.

  ### Returns

  * `{:ok, node}` where `node` adds the duration to today or subtracts it, or

  * `:error` when the line is not a duration counted from today.

  ### Examples

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("in 3 days", locale: :en)
      iex> LocalizePad.Temporal.Relative.match(tokens, locale: :en)
      {:ok, {:binary, :add, {:temporal, {:deictic, :today}},
             {:binary, :mul, {:number, 3}, {:unit, "day"}}}}

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("in 3 metres", locale: :en)
      iex> LocalizePad.Temporal.Relative.match(tokens, locale: :en)
      :error

  """
  @spec match([Token.t()], keyword()) :: {:ok, tuple()} | :error
  def match(tokens, options) when is_list(tokens) do
    locale = Keyword.get(options, :locale, :en)

    leading(tokens, locale) || trailing(tokens, locale) || :error
  end

  # `in 3 days`, `vor 3 Tagen`, `hace 2 meses`, `il y a 3 jours`. Longest
  # phrase first, so a phrase wins over a word that begins it.
  defp leading(tokens, locale) do
    Enum.find_value(@maximum_words..1//-1, &leading_match(tokens, locale, &1))
  end

  defp leading_match(tokens, locale, words) do
    {phrase, rest} = Enum.split(tokens, words)

    counted(direction(phrase, locale, :leading), duration(rest))
  end

  # `3 days ago`. One word: no locale here writes a trailing phrase.
  defp trailing(tokens, locale) do
    {rest, last} = Enum.split(tokens, -1)

    counted(direction(last, locale, :trailing), duration(rest))
  end

  defp counted(nil, _duration), do: nil
  defp counted(_direction, nil), do: nil
  defp counted(:add, duration), do: {:ok, {:binary, :add, today(), duration}}
  defp counted(:sub, duration), do: {:ok, {:binary, :sub, today(), duration}}

  defp direction([], _locale, _position) do
    nil
  end

  defp direction(phrase, locale, position) do
    phrase
    |> Enum.map_join(" ", &(&1.source |> String.trim() |> String.downcase()))
    |> role_direction(locale, position)
  end

  defp role_direction(words, locale, position) do
    case Lexicon.role(words, locale) do
      {:ok, :before} -> :sub
      {:ok, :after} -> :add
      {:ok, :to} -> future(position)
      _not_deictic -> nil
    end
  end

  # A line cannot *begin* with a conversion — `3 metres in feet` needs the
  # metres first — so `in` or `en` opening one is the future rather than a
  # conversion target. At the end of a line it is neither.
  defp future(:leading), do: :add
  defp future(:trailing), do: nil

  defp duration([%Token{kind: :number, value: count}, %Token{kind: :unit, value: unit}])
       when is_number(count) and is_binary(unit) do
    if unit in @time_units do
      {:binary, :mul, {:number, count}, {:unit, unit}}
    end
  end

  defp duration(_tokens) do
    nil
  end

  defp today do
    {:temporal, {:deictic, :today}}
  end
end
