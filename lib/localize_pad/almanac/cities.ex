defmodule LocalizePad.Almanac.Cities do
  @moduledoc false

  # Every city IANA names a zone for, in each locale a reader can ask in,
  # built when this module compiles.
  #
  # The table was read on first use and kept in `:persistent_term`. Every
  # write there is a system-wide garbage collection, and a lazy cache does one
  # per locale while the node is serving requests. Nothing about this table
  # changes at run time: the zones come from `priv/almanac/zone.tab`, which
  # `LocalizePad.Almanac` already reads at compile time, and the names come
  # from CLDR. So it belongs in the module.
  #
  # `Localize.DateTime.Timezone.exemplar_city/3` derives a name from the
  # identifier where CLDR has none, so this covers the whole table rather than
  # the part CLDR has translated.

  alias LocalizePad.Almanac
  alias LocalizePad.Name

  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read — and at compile time
  # nothing has started it.
  {:ok, _started} = Application.ensure_all_started(:localize)

  # `Almanac.zones/0` rather than a second reader for `zone.tab`: one parse,
  # one `@external_resource`, and the zone order is the one the lazy build saw.
  # This module therefore compiles after `Almanac`, which depends on it only
  # at run time, so there is no cycle.
  @cities (for locale <- @locales, into: %{} do
             # Keyed by the same matched id `get/1` looks up, so a caller's
             # atom, string or language tag cannot miss a locale that is here.
             {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

             cities =
               for zone <- Almanac.zones(),
                   {:ok, city} <- [Localize.DateTime.Timezone.exemplar_city(zone, locale)],
                   into: %{} do
                 {Name.normalize(city), zone}
               end

             {id, cities}
           end)

  # The same names with their accents folded away, tried only after the exact
  # name has missed. CLDR writes the city as its own language spells it, so a
  # reader who types `Bogota` for `Bogotá` or `Reykjavik` for `Reykjavík` is
  # not making a mistake. No two names in any locale fold to one today; if
  # ever two do, the first by name wins and the exact spelling still reaches
  # both.
  @folded (for {id, cities} <- @cities, into: %{} do
             {id, Name.folded_index(cities)}
           end)

  # The longest name in any locale, in characters. A reader's words are
  # gathered up to this length and no further, which is what bounds the search
  # for a name written in several of them. Counting words instead cannot work:
  # a name holds commas, parentheses, hyphens and a katakana middle dot, and
  # how many tokens those become is the tokenizer's business, not this table's.
  @maximum_length @cities
                  |> Map.values()
                  |> Enum.flat_map(&Map.keys/1)
                  |> Enum.map(&String.length/1)
                  |> Enum.max()

  @doc false
  @spec get(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def get(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@cities, id, %{})
      {:error, _reason} -> %{}
    end
  end

  @doc false
  @spec folded(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def folded(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@folded, id, %{})
      {:error, _reason} -> %{}
    end
  end

  @doc false
  @spec maximum_length() :: pos_integer()
  def maximum_length do
    @maximum_length
  end
end
