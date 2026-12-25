defmodule LocalizePad.Almanac.Cities do
  @moduledoc """
  Every city IANA names a time zone for, and where it is.

  A name resolves to the zone of the city, in the reader's own language and in
  English, and the zone to the city's coordinates. This is a far wider
  vocabulary than `LocalizePad.Almanac.Zones`, and deliberately so: `Yap` and
  `Thule` are words that would be dangerous to treat as places in an ordinary
  note, and are plainly places in a line that has already asked for a sunrise.

  The names are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for. The coordinates are the same in every language,
  so they are read when this module compiles.

  ## Where the data comes from

  The zones and their coordinates are IANA's own table,
  `priv/almanac/zone.tab`, public domain and shipped with every copy of tzdb.
  Its precision is the arc-minute or better, and its city is the city the zone
  is named for. The names are CLDR's, read through Localize, which derives one
  from the identifier where CLDR has none.

  """

  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Names, Point, Table}
  alias LocalizePad.{Locales, Name}

  @table Path.join([:code.priv_dir(:localize_pad), "almanac", "zone.tab"])
  @external_resource @table

  # IANA writes each zone's principal city as ISO 6709: a sign, then degrees
  # and minutes and optionally seconds, run together with no separator —
  # `+415100-0873900` is Chicago. Read once, at compile time, into a map from
  # zone identifier to `{longitude, latitude}` in the order Astro takes them.
  @coordinates (for line <- File.stream!(@table),
                    not String.starts_with?(line, "#"),
                    [_country, point, zone | _comment] = String.split(line, "\t"),
                    into: %{} do
                  {String.trim(zone), Point.parse(point)}
                end)

  @doc """
  Resolves the name of a city to its time zone.

  ### Arguments

  * `name` is a city, in any case, with or without its accents.

  * `locale` is the locale the name is written in. English names are read in
    every locale. The default is `:en`.

  ### Returns

  * `{:ok, identifier}` where `identifier` is an IANA zone identifier, or

  * `:error` when IANA names no zone for such a city.

  ### Examples

      iex> LocalizePad.Almanac.Cities.resolve("Kairo", :de)
      {:ok, "Africa/Cairo"}

      iex> LocalizePad.Almanac.Cities.resolve("Atlantis")
      :error

  """
  @spec resolve(String.t(), Locales.locale()) :: {:ok, String.t()} | :error
  def resolve(name, locale \\ :en) when is_binary(name) do
    Names.resolve(__MODULE__, name, locale)
  end

  @doc """
  The coordinates of a zone's principal city.

  ### Arguments

  * `zone` is an IANA zone identifier.

  ### Returns

  * `{:ok, {longitude, latitude}}`, in the order Astro takes them, or

  * `:error` when the zone is not in IANA's table, which is the case for the
    backward-compatibility links it deliberately leaves out.

  ### Examples

      iex> {:ok, {longitude, latitude}} = LocalizePad.Almanac.Cities.coordinates("America/Chicago")
      iex> {Float.round(longitude, 2), Float.round(latitude, 2)}
      {-87.65, 41.85}

      iex> LocalizePad.Almanac.Cities.coordinates("Middle/Earth")
      :error

  """
  @spec coordinates(String.t()) :: {:ok, {float(), float()}} | :error
  def coordinates(zone) when is_binary(zone) do
    Map.fetch(@coordinates, zone)
  end

  @doc """
  The length of the longest name a locale can match, in characters.

  A reader's words are gathered up to this length and no further, which is what
  bounds the search for a name written in several of them. Counting words
  instead cannot work: a name holds commas, parentheses, hyphens and a katakana
  middle dot, and how many tokens those become is the tokenizer's business.

  ### Arguments

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * A positive integer.

  ### Example

      iex> LocalizePad.Almanac.Cities.maximum_length(:en) >= String.length("New Salem, North Dakota")
      true

  """
  @spec maximum_length(Locales.locale()) :: pos_integer()
  def maximum_length(locale \\ :en) do
    locale_id = Names.locale_id(locale)
    :ok = Table.ensure(__MODULE__, locale_id)
    {:ok, length} = Table.lookup(__MODULE__, locale_id, :maximum_length)

    length
  end

  @doc """
  The zones whose cities are named here.

  ### Returns

  * A list of IANA identifiers.

  ### Example

      iex> "Europe/Paris" in LocalizePad.Almanac.Cities.zones()
      true

  """
  @spec zones() :: [String.t()]
  def zones do
    Map.keys(@coordinates)
  end

  @doc false
  @impl Table
  def rows(locale_id) do
    # The reader's own language first, then English, because somebody pasting a
    # booking confirmation is not switching locale first.
    cities = [cities(locale_id), cities(:en)]
    names = Names.rows(Enum.map(cities, &by_name/1))

    [{:maximum_length, longest(cities, names)} | names]
  end

  defp cities(locale_id) do
    for zone <- zones(),
        {:ok, city} <- [Localize.DateTime.Timezone.exemplar_city(zone, locale_id)] do
      {city, zone}
    end
  end

  defp by_name(cities) do
    Map.new(cities, fn {city, zone} -> {Name.normalize(city), zone} end)
  end

  # A name may be typed as CLDR writes it, which can carry format characters
  # the key has lost, or folded, which can be longer: `ß` is `ss`.
  defp longest(cities, names) do
    written = for {city, _zone} <- List.flatten(cities), do: String.length(city)
    keys = for {{_kind, name}, _zone} <- names, do: String.length(name)

    Enum.max(written ++ keys)
  end
end
