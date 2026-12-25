defmodule LocalizePad.Temporal.Recurrence.Excluded do
  @moduledoc false

  # The weekdays a line leaves out: `every day except Sunday`, `every Monday to
  # Friday but not Wednesday`, `日曜日以外の毎日`.
  #
  # Only weekdays can be left out. An exception naming anything else, `except in
  # June` or `except the first`, is one no rule here can keep to, and the line
  # is refused rather than answered as though it were not there.

  alias LocalizePad.{Lexicon, Locales}
  alias LocalizePad.Temporal.Recurrence.WeekdayList

  @doc false
  # The words with the exception blanked out of them, so that every other word
  # keeps its place, then the weekdays left out and where the exception starts.
  @spec split([String.t()], Locales.locale(), Locales.locale()) ::
          {:ok, [String.t()], [1..7], non_neg_integer() | nil} | :error
  def split(words, locale, lexicon_locale) do
    phrases = Lexicon.exceptions(lexicon_locale)

    case locate(words, phrases) do
      {kind, index, length} ->
        words
        |> excluded(kind, index, length, locale, lexicon_locale)
        |> settle(kind, words)

      nil ->
        {:ok, words, [], nil}
    end
  end

  # A word such as `but` is an exception only where a weekday follows it.
  defp settle(:error, :maybe, words) do
    {:ok, words, [], nil}
  end

  defp settle(result, _kind, _words) do
    result
  end

  # The first phrase in the line, with where it starts and how many words it is.
  defp locate(words, phrases) do
    words = Enum.map(words, &String.replace(&1, "’", "'"))

    Enum.find_value(0..(length(words) - 1)//1, fn index ->
      opening = phrase_at(Enum.drop(words, index), phrases)

      if opening do
        {phrase, kind} = opening
        {kind, index, length(phrase)}
      end
    end)
  end

  defp phrase_at(words, phrases) do
    Enum.find(phrases, fn {phrase, _kind} -> List.starts_with?(words, phrase) end)
  end

  # Japanese writes the days first: `日曜日以外`. They are the run of days and
  # joining words that ends where the exception begins.
  defp excluded(words, :after, index, length, locale, lexicon_locale) do
    run =
      words
      |> Enum.take(index)
      |> Enum.reverse()
      |> Enum.take_while(&WeekdayList.part?(&1, locale, lexicon_locale))
      |> Enum.reverse()

    with {:ok, days, _used} <- WeekdayList.take(run, locale, lexicon_locale) do
      start = index - length(run)

      {:ok, blank(words, start, index + length), days, start}
    end
  end

  defp excluded(words, _before, index, length, locale, lexicon_locale) do
    following = Enum.drop(words, index + length)

    with {:ok, days, used} <- WeekdayList.take(following, locale, lexicon_locale) do
      {:ok, blank(words, index, index + length + used), days, index}
    end
  end

  defp blank(words, first, finish) do
    words
    |> Enum.with_index()
    |> Enum.map(fn {word, index} ->
      if index >= first and index < finish do
        ""
      else
        word
      end
    end)
  end
end
