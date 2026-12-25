defmodule LocalizePad.Temporal.Recurrence.WeekdayList do
  @moduledoc false

  # The weekdays a line names together: `Monday and Wednesday`, `Mon, Wed,
  # Fri`, `Monday to Friday`, `月水金`.
  #
  # A list is the first weekday in the line and every other joined to it by
  # nothing but the words and marks that join. Any other word ends it, so `every
  # Monday call Sun Microsystems` is Mondays and no Sunday.

  alias LocalizePad.Almanac.Weekdays
  alias LocalizePad.{Lexicon, Locales}

  # The marks that join and the marks that span mean the same in every locale
  # here. The words are the lexicon's; see `LocalizePad.Lexicon.link/2`.
  @joining_marks [",", "、", "・", "/", "&", "+"]
  @spanning_marks ["-", "–", "—", "~", "〜", "～", "->", "→"]

  @comma ~r/(?<=[,、])|(?=[,、])/u
  @dash ~r/[-–—~〜～]/u

  @doc false
  @spec split([String.t()], Locales.locale()) :: [String.t()]
  def split(words, locale) do
    words
    |> Enum.flat_map(&String.split(&1, @comma, trim: true))
    |> Enum.flat_map(&split_word(&1, locale))
    |> restore(locale)
  end

  # The Japanese dictionary has `と金`, a piece in shogi, so `月曜日と金曜日`
  # arrives as `月曜日`, `と金` and `曜日`. The joining word is parted from the
  # day it has taken the front of.
  defp restore([word, next | rest], locale) do
    {opening, last} = String.split_at(word, -1)

    if parted?(opening, last <> next, next, locale) do
      [opening, last <> next | restore(rest, locale)]
    else
      [word | restore([next | rest], locale)]
    end
  end

  defp restore(words, _locale) do
    words
  end

  defp parted?(opening, day, next, locale) do
    weekday?(day, locale) and link(opening, locale) != :error and link(next, locale) == :error
  end

  @doc false
  @spec find([String.t()], Locales.locale(), Locales.locale()) ::
          {[1..7], non_neg_integer() | nil}
  def find(words, locale, lexicon_locale) do
    {before, rest} = Enum.split_while(words, &(not weekday?(&1, locale)))

    case take(rest, locale, lexicon_locale) do
      {:ok, days, _used} -> {days, length(before)}
      :error -> {[], nil}
    end
  end

  # The list the words open with, after any words that join, and how many of
  # them it takes.
  @doc false
  @spec take([String.t()], Locales.locale(), Locales.locale()) ::
          {:ok, [1..7], non_neg_integer()} | :error
  def take(words, locale, lexicon_locale) do
    {_links, rest} = take_links(words, lexicon_locale, [])

    with {:ok, day, rest} <- next_day(rest, locale) do
      {days, rest} = collect(rest, [day], locale, lexicon_locale)

      {:ok, Enum.sort(Enum.uniq(days)), length(words) - length(rest)}
    end
  end

  # Whether a word may stand in a list, as a day or between two.
  @doc false
  @spec part?(String.t(), Locales.locale(), Locales.locale()) :: boolean()
  def part?(word, locale, lexicon_locale) do
    weekday?(word, locale) or link(word, lexicon_locale) != :error
  end

  @doc false
  @spec weekday?(String.t(), Locales.locale()) :: boolean()
  def weekday?(word, locale) do
    match?({:ok, _day}, Weekdays.resolve(word, locale))
  end

  # `days` holds the days read so far, the latest first, since that is the one
  # a span runs from.
  defp collect(words, [latest | _earlier] = days, locale, lexicon_locale) do
    {links, rest} = take_links(words, lexicon_locale, [])

    case next_day(rest, locale) do
      {:ok, day, rest} ->
        collect(rest, reached(latest, day, links) ++ days, locale, lexicon_locale)

      :error ->
        {days, words}
    end
  end

  defp next_day([word | rest], locale) do
    with {:ok, day} <- Weekdays.resolve(word, locale) do
      {:ok, day, rest}
    end
  end

  defp next_day([], _locale) do
    :error
  end

  defp reached(latest, day, links) do
    if :span in links do
      [day | span(latest, day)]
    else
      [day]
    end
  end

  # A span may run over the end of the week, as `Saturday to Monday` does.
  defp span(first, last) when first <= last do
    Enum.to_list(first..last)
  end

  defp span(first, last) do
    Enum.to_list(first..7) ++ Enum.to_list(1..last)
  end

  defp take_links([], _locale, links) do
    {links, []}
  end

  defp take_links([word | rest] = words, locale, links) do
    case link(word, locale) do
      {:ok, link} -> take_links(rest, locale, [link | links])
      :error -> {links, words}
    end
  end

  defp link(word, _locale) when word in @joining_marks do
    {:ok, :join}
  end

  defp link(word, _locale) when word in @spanning_marks do
    {:ok, :span}
  end

  # The marker may be said again for each day: `every Monday and every Friday`.
  defp link(word, locale) do
    if Lexicon.every?(word, locale) do
      {:ok, :join}
    else
      Lexicon.link(word, locale)
    end
  end

  # Two weekdays may be written as one word, with a dash between them
  # (`Mon-Fri`) or, in Japanese, with nothing (`土日`).
  defp split_word(word, locale) do
    if weekday?(word, locale) do
      [word]
    else
      weekdays_in(String.split(word, @dash, include_captures: true), locale) ||
        weekdays_in(String.graphemes(word), locale) ||
        [word]
    end
  end

  defp weekdays_in([_first, _second | _rest] = pieces, locale) do
    if Enum.all?(pieces, &(&1 in @spanning_marks or weekday?(&1, locale))) do
      pieces
    end
  end

  defp weekdays_in(_pieces, _locale) do
    nil
  end
end
