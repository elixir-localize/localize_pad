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

  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Names, Table}
  alias LocalizePad.{Locales, Name}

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
  @spec resolve(String.t(), Locales.locale()) :: {:ok, atom()} | :error
  def resolve(name, locale \\ :en) when is_binary(name) do
    Names.resolve(__MODULE__, name, locale)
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
        name <- [currency.name | Map.values(currency.count || %{})],
        is_binary(name),
        into: %{} do
      {Name.normalize(name), code}
    end
  end
end
