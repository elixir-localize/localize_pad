defmodule LocalizePad.Almanac.Weekdays do
  @moduledoc """
  The names people write for a day of the week, and the number each means.

  Days are numbered as ISO 8601 does, from Monday.

  A name is read in the reader's own language and no other, in full or
  abbreviated as CLDR abbreviates it.

  The names are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for.

  ## Where the names come from

  All of them are CLDR's, read through Localize, but for one form made here.
  CLDR has only the singular, and `Mondays` is written as readily. So each name
  is also read with an `s`, which is how English and French write several and
  how German writes a habit. It is added only where it is not already another
  name.

  """

  @behaviour LocalizePad.Almanac.Names
  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Locales, Names, Table}

  @doc """
  Resolves the name of a day of the week to its number.

  ### Arguments

  * `name` is the name of a day of the week, in any case, with or without its accents.

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * `{:ok, number}` where `number` is from 1 for Monday to 7 for Sunday, or

  * `:error` when the name is not a day of the week in that language.

  ### Examples

      iex> LocalizePad.Almanac.Weekdays.resolve("Montag", :de)
      {:ok, 1}

      iex> LocalizePad.Almanac.Weekdays.resolve("miercoles", :es)
      {:ok, 3}

      iex> LocalizePad.Almanac.Weekdays.resolve("breakfast")
      :error

  """
  @impl Names
  @spec resolve(String.t(), Locales.locale()) :: {:ok, 1..7} | :error
  def resolve(name, locale \\ :en) do
    Names.resolve(__MODULE__, name, locale)
  end

  @doc """
  The length of the longest name a locale can match, in characters.

  ### Arguments

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * An integer.

  ### Example

      iex> LocalizePad.Almanac.Weekdays.maximum_length(:de) >= String.length("Donnerstag")
      true

  """
  @impl Names
  @spec maximum_length(Locales.locale()) :: non_neg_integer()
  def maximum_length(locale \\ :en) do
    Names.maximum_length(__MODULE__, locale)
  end

  @doc false
  @impl Table
  def rows(locale_id) do
    locale_id
    |> Localize.Calendar.days()
    |> Names.calendar_layers()
    |> Names.rows()
  end
end
