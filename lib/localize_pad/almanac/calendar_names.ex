defmodule LocalizePad.Almanac.CalendarNames do
  @moduledoc """
  Whether some text holds the name of a month or of a day of the week.

  This is the question a date scanner asks before it offers text to a date
  parser. `LocalizePad.Almanac.Months` and `LocalizePad.Almanac.Weekdays`
  answer a different one, which month or day a whole word names.

  A name is looked for in the reader's own language and no other, in full or
  abbreviated as CLDR abbreviates it, and may stand anywhere in the text. A
  name shorter than three characters is not looked for, since it would be found
  inside almost any word.

  The names are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for.

  ## Where the names come from

  All of them are CLDR's, read through Localize.

  """

  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Locales, Table}

  @minimum_length 3

  @doc """
  Whether some text holds the name of a month or of a day of the week.

  ### Arguments

  * `text` is any text, in any case.

  * `locale` is the locale the text is written in. The default is `:en`.

  ### Returns

  * `true` or `false`.

  ### Examples

      iex> LocalizePad.Almanac.CalendarNames.in?("12 June 2026")
      true

      iex> LocalizePad.Almanac.CalendarNames.in?("am Donnerstag", :de)
      true

      iex> LocalizePad.Almanac.CalendarNames.in?("3 kg of flour")
      false

  """
  @spec in?(String.t(), Locales.locale()) :: boolean()
  def in?(text, locale \\ :en)

  def in?(text, locale) when is_binary(text) do
    {:ok, pattern} = Table.fetch(__MODULE__, locale, :pattern)

    text
    |> String.downcase()
    |> String.contains?(pattern)
  end

  def in?(_not_text, _locale) do
    false
  end

  # One row holding every name, where the other datasets have a row for each:
  # the question is put to all of them at once. They are kept as the pattern a
  # search compiles them into, which takes a hundred times longer to build than
  # to use.
  @doc false
  @impl Table
  def rows(locale_id) do
    names =
      [Localize.Calendar.months(locale_id), Localize.Calendar.days(locale_id)]
      |> Enum.flat_map(&written/1)
      |> Enum.map(&String.downcase/1)
      |> Enum.uniq()

    [{:pattern, pattern(names)}]
  end

  # Nothing is found by an empty list, and compiling one raises.
  defp pattern([]) do
    []
  end

  defp pattern(names) do
    :binary.compile_pattern(names)
  end

  defp written({:ok, %{format: format}}) do
    for width <- [:wide, :abbreviated],
        {_number, name} <- Map.get(format, width, %{}),
        is_binary(name) and String.length(name) >= @minimum_length do
      name
    end
  end

  defp written(_no_names) do
    []
  end
end
