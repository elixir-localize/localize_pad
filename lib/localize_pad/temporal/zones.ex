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
  `LocalizePad.Almanac.Zones`. Zone abbreviations (`PST`, `JST`), IANA
  identifiers, GMT offsets and CLDR localized zone names (`Pacific Time`,
  `Mitteleuropäische Zeit`) are all handled by `Calendrical.TimeZone.resolve/3`.
  This module asks the first and then the second.

  """

  alias LocalizePad.{Almanac, Locales}

  defstruct [:name]

  @type t :: %__MODULE__{name: String.t()}

  # Names shaped like a zone identifier rather than an English word: an
  # all-caps abbreviation (`PST`, `JST`), an IANA path (`Asia/Tokyo`), a GMT
  # offset, or a CLDR zone name (`Pacific Time`).
  #
  # The shape test matters for cost as much as for correctness — without it,
  # every word of every line would be handed to the zone resolver.
  @zone_shaped ~r/^([A-Z]{2,5}|.+\/.+|(GMT|UTC)[-+].+|.*\bTime)$/u

  @doc """
  Resolves a name to a zone.

  ### Arguments

  * `name` - a city, country, airport code, zone abbreviation or IANA
    identifier.

  ### Returns

  * `{:ok, zone}` where zone is a `t:LocalizePad.Temporal.Zones.t/0`.

  * `:error` when the name is not a zone — which is the common case, since
    most words are not.

  ### Examples

      iex> LocalizePad.Temporal.Zones.resolve("Sydney")
      {:ok, %LocalizePad.Temporal.Zones{name: "Australia/Sydney"}}

      iex> LocalizePad.Temporal.Zones.resolve("LAX")
      {:ok, %LocalizePad.Temporal.Zones{name: "America/Los_Angeles"}}

      iex> LocalizePad.Temporal.Zones.resolve("breakfast")
      :error

  """
  @spec resolve(String.t(), Locales.locale()) :: {:ok, t()} | :error
  def resolve(name, locale \\ :en) when is_binary(name) do
    case Almanac.Zones.resolve(name, locale) do
      {:ok, zone} -> {:ok, %__MODULE__{name: zone}}
      :error -> via_calendrical(name)
    end
  end

  defp via_calendrical(name) do
    if Regex.match?(@zone_shaped, name) do
      case Calendrical.TimeZone.resolve(name, NaiveDateTime.utc_now()) do
        {:ok, %DateTime{time_zone: zone}} -> {:ok, %__MODULE__{name: zone}}
        _other -> :error
      end
    else
      :error
    end
  end
end
