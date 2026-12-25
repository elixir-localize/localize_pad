defmodule LocalizePad.Almanac.Currencies do
  @moduledoc """
  The names people write for a currency, and the ISO 4217 code each means.

  A currency is named differently by number, so `Australian dollar` and
  `Australian dollars` are both `:AUD`. Only currencies that are legal tender
  are named.

  A name is read in the reader's own language and no other. Symbols and codes
  are not names, and are not here.

  The names are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for.

  ## Where the names come from

  All of them are CLDR's, read through Localize: the display name and every
  plural form. Nothing here is written by hand, and the same data writes the
  answer.

  """

  @behaviour LocalizePad.Almanac.Names
  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Locales, Names, Table}
  alias LocalizePad.Name

  @doc """
  Resolves the name of a currency to its code.

  ### Arguments

  * `name` is the name of a currency, in any case, with or without its accents.

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * `{:ok, code}` where `code` is an ISO 4217 code as an atom, or

  * `:error` when the name is not a currency in that language.

  ### Examples

      iex> LocalizePad.Almanac.Currencies.resolve("Australischer Dollar", :de)
      {:ok, :AUD}

      iex> LocalizePad.Almanac.Currencies.resolve("breakfast")
      :error

  """
  @impl Names
  @spec resolve(String.t(), Locales.locale()) :: {:ok, atom()} | :error
  def resolve(name, locale \\ :en) do
    Names.resolve(__MODULE__, name, locale)
  end

  @doc """
  Every name CLDR has for a currency, its plural forms included.

  ### Arguments

  * `code` is an ISO 4217 code as an atom.

  * `locale` is the locale to name it in. The default is `:en`.

  ### Returns

  * A list of names as CLDR writes them, which is empty for a code it has no
    name for.

  ### Example

      iex> :AUD |> LocalizePad.Almanac.Currencies.names() |> Enum.sort()
      ["Australian Dollar", "Australian dollar", "Australian dollars"]

  """
  @spec names(atom(), Locales.locale()) :: [String.t()]
  def names(code, locale \\ :en) do
    case Localize.Locale.get(Locales.id(locale), [:currencies, code]) do
      {:ok, currency} -> written(currency)
      {:error, _reason} -> []
    end
  end

  @doc """
  The length of the longest name a locale can match, in characters.

  ### Arguments

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * An integer.

  ### Example

      iex> LocalizePad.Almanac.Currencies.maximum_length(:en) >= String.length("New Zealand dollars")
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
    Names.rows([currencies(locale_id)])
  end

  defp currencies(locale_id) do
    case Localize.Locale.get(locale_id, [:currencies]) do
      {:ok, currencies} -> by_name(currencies)
      {:error, _reason} -> %{}
    end
  end

  defp by_name(currencies) do
    for {code, currency} <- currencies,
        currency.tender,
        name <- written(currency),
        into: %{} do
      {Name.normalize(name), code}
    end
  end

  defp written(currency) do
    [currency.name | Map.values(currency.count || %{})]
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
  end
end
