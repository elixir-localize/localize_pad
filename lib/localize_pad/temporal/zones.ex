defmodule LocalizePad.Temporal.Zones do
  @moduledoc """
  Resolves the names people actually type — `Sydney`, `LAX`, `PST`, `Japan` —
  into IANA time zones.

  ## A zone is never a value on its own

  `Sydney` alone is not a time. Only `6pm Sydney`, or a conversion target in
  `… in Chicago`, means anything, and the evaluator declines a bare zone. That
  keeps `flight to Paris` an ordinary note rather than a clock reading.

  ## What is delegated

  City names, country names and airport codes are data, and live in
  `LocalizePad.Almanac.Zones`. Zone abbreviations (`PST`, `MEZ`), IANA
  identifiers and the names CLDR gives a zone (`Pacific Time`) are read by
  `Localize.DateTime.Timezone.parse_zone/2`. This module asks the first and
  then the second.

  ## An abbreviation names a place

  `PST` is where Los Angeles keeps its clock, whatever time of year it is
  written in, so `6pm PST` in July is six in the evening there. Nobody who
  writes it means the hour a strict reading gives, and `PDT` and `PST` are one
  zone. That is also why no date is needed to read one.

  """

  alias Localize.DateTime.Timezone
  alias Localize.TimeZoneDatabase
  alias LocalizePad.{Almanac, Locales}

  defstruct [:name]

  @type t :: %__MODULE__{name: String.t()}

  # Names shaped like a zone identifier rather than an English word: an
  # all-caps abbreviation (`PST`, `JST`), an offset (`GMT+2`, `+02:00`), an IANA
  # path (`Asia/Tokyo`), or a CLDR zone name (`Pacific Time`).
  #
  # The shape test matters for cost as much as for correctness — without it,
  # every word of every line would be handed to the zone resolver.
  @zone_shaped ~r/^([A-Z]{2,5}|(?i:gmt|utc)(\s?[-+−]\d.*)?|[-+−]\d\d:\d\d|.+\/.+|.*\bTime)$/u

  @doc """
  Resolves a name to a zone.

  ### Arguments

  * `name` - a city, country, airport code, zone abbreviation or IANA
    identifier.

  * `locale` - the locale the name is written in. Defaults to `:en`, whose
    abbreviations are read in every locale.

  ### Returns

  * `{:ok, zone}` where zone is a `t:LocalizePad.Temporal.Zones.t/0`.

  * `:error` when the name is not a zone — which is the common case, since
    most words are not.

  ### Examples

      iex> LocalizePad.Temporal.Zones.resolve("Sydney")
      {:ok, %LocalizePad.Temporal.Zones{name: "Australia/Sydney"}}

      iex> LocalizePad.Temporal.Zones.resolve("LAX")
      {:ok, %LocalizePad.Temporal.Zones{name: "America/Los_Angeles"}}

      iex> LocalizePad.Temporal.Zones.resolve("PDT")
      {:ok, %LocalizePad.Temporal.Zones{name: "America/Los_Angeles"}}

      iex> LocalizePad.Temporal.Zones.resolve("MEZ", :de)
      {:ok, %LocalizePad.Temporal.Zones{name: "Europe/Berlin"}}

      iex> LocalizePad.Temporal.Zones.resolve("GMT+2")
      {:ok, %LocalizePad.Temporal.Zones{name: "+02:00"}}

      iex> LocalizePad.Temporal.Zones.resolve("breakfast")
      :error

  """
  @spec resolve(String.t(), Locales.locale()) :: {:ok, t()} | :error
  def resolve(name, locale \\ :en) when is_binary(name) do
    case Almanac.Zones.resolve(name, locale) do
      {:ok, zone} -> {:ok, %__MODULE__{name: zone}}
      :error -> written_as_zone(name, locale)
    end
  end

  # English is asked first, in every locale. `EST` is an abbreviation only
  # there; to the rest it is an old identifier for a zone without summer time,
  # which is Panama and not New York. The locale's own come second: `MEZ` in
  # German, `BST` in British English, `AEST` in Australian.
  defp written_as_zone(name, locale) do
    if Regex.match?(@zone_shaped, name) do
      [:en, locale]
      |> Enum.uniq()
      |> Enum.find_value(:error, &named_zone(name, &1))
    else
      :error
    end
  end

  # The name of a fixed offset's zone is the offset, `+02:00`.
  defp fixed(offset) do
    %__MODULE__{name: TimeZoneDatabase.fixed_offset_zone(offset)}
  end

  defp named_zone(name, locale) do
    case Timezone.parse_zone(name, locale: locale) do
      {:ok, {:zone, zone, _type}} -> {:ok, %__MODULE__{name: zone}}
      {:ok, {:offset, offset}} -> {:ok, fixed(offset)}
      _no_zone -> nil
    end
  end
end
