defmodule LocalizePad.Almanac.Locales do
  @moduledoc """
  Which locale's names a reader's locale reads.

  A caller names a locale in any of the ways Localize accepts, and the names
  are kept under a CLDR locale id. This is the only place one becomes the
  other.

  """

  @typedoc "A locale as a caller may give it."
  @type locale :: Localize.LanguageTag.t() | String.t() | atom()

  @doc """
  The CLDR locale id whose names a locale reads.

  ### Arguments

  * `locale` is a locale identifier or a `t:Localize.LanguageTag.t/0`.

  ### Returns

  * A CLDR locale id. It is `:en` for a locale Localize cannot match, which has
    no names of its own, since English is read everywhere.

  ### Examples

      iex> LocalizePad.Almanac.Locales.id("de-AT")
      :de

      iex> LocalizePad.Almanac.Locales.id("not a locale")
      :en

  """
  @spec id(locale()) :: atom()
  def id(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, locale_id} -> locale_id
      {:error, _reason} -> :en
    end
  end
end
