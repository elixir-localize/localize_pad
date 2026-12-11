defmodule LocalizePad.Temporal.Zones.Tables do
  @moduledoc false

  # The city, country and known-name tables for every locale a reader can ask
  # in, built when this module compiles.
  #
  # All three were built on first use and kept in `:persistent_term`. Every
  # write there is a system-wide garbage collection, and a lazy cache does one
  # per locale while the node is serving requests. The zones covered are
  # `Zones.zones/0`, a list written in that file, and the names come from
  # CLDR, so none of it changes while the node runs.
  #
  # The builders stay in `Zones` rather than moving here: which countries have
  # exactly one zone, and why a country name may stand for one at all, is
  # about zones and belongs beside the module that documents them. This module
  # compiles after `Zones`, which depends on it only at run time, so there is
  # no cycle.

  alias LocalizePad.Name
  alias LocalizePad.Temporal.Zones

  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read — and at compile time
  # nothing has started it.
  {:ok, _started} = Application.ensure_all_started(:localize)

  @cities (for locale <- @locales, into: %{} do
             # Keyed by the same matched id the readers below look up, so a
             # caller's atom, string or language tag cannot miss a locale that
             # is here.
             {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

             {id, Zones.build_cities(locale)}
           end)

  @countries (for locale <- @locales, into: %{} do
                {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

                {id, Zones.build_countries(locale)}
              end)

  # The same names with their accents folded away, tried only after every
  # exact name has missed. CLDR writes a city and a country as its own
  # language spells them, so a reader who types `Bogota` for `Bogotá` or
  # `Zurich` for `Zürich` is not making a mistake.
  @folded_cities (for {id, cities} <- @cities, into: %{} do
                    {id, Name.folded_index(cities)}
                  end)

  @folded_countries (for {id, countries} <- @countries, into: %{} do
                       {id, Name.folded_index(countries)}
                     end)

  @doc false
  @spec cities(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def cities(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@cities, id, %{})
      {:error, _reason} -> %{}
    end
  end

  @doc false
  @spec countries(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def countries(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@countries, id, %{})
      {:error, _reason} -> %{}
    end
  end

  @doc false
  @spec folded_cities(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def folded_cities(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@folded_cities, id, %{})
      {:error, _reason} -> %{}
    end
  end

  @doc false
  @spec folded_countries(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def folded_countries(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@folded_countries, id, %{})
      {:error, _reason} -> %{}
    end
  end
end
