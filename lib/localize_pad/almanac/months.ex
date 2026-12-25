defmodule LocalizePad.Almanac.Months do
  @moduledoc """
  The names people write for a month, and the number each means.

  Months are those of the Gregorian calendar, numbered from January.

  A name is read in the reader's own language and no other, in full or
  abbreviated as CLDR abbreviates it.

  The names are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for.

  ## Where the names come from

  All of them are CLDR's, read through Localize, but for one form made here.
  CLDR has only the singular, so each name is also read with an `s`, which is
  how English writes several and German the genitive, `des Januars`. It is
  added only where it is not already another name.

  """

  @behaviour LocalizePad.Almanac.Names
  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Locales, Names, Table}

  @doc """
  Resolves the name of a month to its number.

  ### Arguments

  * `name` is the name of a month, in any case, with or without its accents.

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * `{:ok, number}` where `number` is from 1 to 12, or

  * `:error` when the name is not a month in that language.

  ### Examples

      iex> LocalizePad.Almanac.Months.resolve("März", :de)
      {:ok, 3}

      iex> LocalizePad.Almanac.Months.resolve("fevrier", :fr)
      {:ok, 2}

      iex> LocalizePad.Almanac.Months.resolve("breakfast")
      :error

  """
  @impl Names
  @spec resolve(String.t(), Locales.locale()) :: {:ok, 1..12} | :error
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

      iex> LocalizePad.Almanac.Months.maximum_length(:en) >= String.length("September")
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
    |> Localize.Calendar.months()
    |> Names.calendar_layers()
    |> Names.rows()
  end
end
