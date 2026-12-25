defmodule LocalizePad.Temporal.TimeRange do
  @moduledoc false

  # Finds the dash in `9:00-17:00`.
  #
  # ISO 8601 writes an offset from UTC the way everybody else writes a range,
  # so the parser reads `9:00-17:00` as nine o'clock, seventeen hours behind
  # UTC. An offset is written after a date in ISO 8601's own form, or with a
  # space before its sign and none after it, `18:00 -05:00`, or after the name
  # of what it is an offset from, `9:00 GMT-05:00`. Any other dash between two
  # times is a range.

  alias LocalizePad.Almanac.HourMarkers
  alias LocalizePad.Locales

  # A time to the minute, or an hour with a word that makes it one. The second
  # time is looked at and not taken, since it may begin a range of its own.
  @time "(?:午[前後]\\s?)?\\d{1,2}((?::\\d{2}){0,2})(?![\\p{N}:])(?:\\s?([ap]\\.?\\s?m\\b\\.?|\\p{L}+))?"

  @between_times Regex.compile!(
                   "(?<![\\p{N}:.,])#{@time}(\\s*[-–—−~〜～]\\s*)(?=#{@time})",
                   "iu"
                 )

  # What an offset looks like. None is further behind UTC than eleven hours,
  # but for one that is kept only on ships.
  @offset ~r/^(?:0\d|1[01]):[0-5]\d(?![\p{N}:])/u

  @offset_from_utc ~r/^(?:0?\d|1[0-2]):[0-5]\d(?![\p{N}:])/u

  @utc ["gmt", "utc"]

  @iso_date ~r/\d{4}-\d\d-\d\d[T\s]$/

  @day_periods ["am", "pm"]

  # A dash that is not also a minus sign.
  @typographic ["–", "—", "~", "〜", "～"]

  @doc false
  @spec dashes(String.t(), Locales.locale()) :: [{non_neg_integer(), pos_integer()}]
  def dashes(text, locale) do
    @between_times
    |> Regex.scan(text, return: :index)
    |> Enum.filter(&range?(&1, text, locale))
    |> Enum.map(fn [_whole, _minutes, _word, dash | _next] -> dash end)
  end

  @doc false
  @spec typographic?(String.t()) :: boolean()
  def typographic?(source) do
    source in @typographic
  end

  defp range?([{start, _length}, minutes, word, dash | next], text, locale) do
    {next_minutes, next_word} = parts(next)

    time?(minutes, word, text, locale) and time?(next_minutes, next_word, text, locale) and
      not offset?(start, dash, text) and not offset_from_utc?(word, dash, text)
  end

  # A group that matched nothing at the end of the pattern is left out.
  defp parts([minutes, word]) do
    {minutes, word}
  end

  defp parts([minutes]) do
    {minutes, {-1, 0}}
  end

  defp time?({_start, length}, _word, _text, _locale) when length > 0 do
    true
  end

  defp time?(_no_minutes, {_start, 0}, _text, _locale) do
    false
  end

  defp time?(_no_minutes, {start, length}, text, locale) do
    word = binary_part(text, start, length)

    day_period?(word) or word in HourMarkers.words(locale)
  end

  defp day_period?(word) do
    letters = String.replace(word, ~r/[.\s]/u, "")

    String.downcase(letters) in @day_periods
  end

  defp offset?(start, {dash_start, dash_length}, text) do
    dash = binary_part(text, dash_start, dash_length)
    finish = dash_start + dash_length
    before = binary_part(text, 0, start)

    Regex.match?(@offset, binary_part(text, finish, byte_size(text) - finish)) and
      (signed?(dash) or (dash in ["-", "−"] and Regex.match?(@iso_date, before)))
  end

  defp offset_from_utc?({_start, 0}, _dash, _text) do
    false
  end

  defp offset_from_utc?({start, length}, {dash_start, dash_length}, text) do
    word = binary_part(text, start, length)
    dash = binary_part(text, dash_start, dash_length)
    finish = dash_start + dash_length

    String.downcase(word) in @utc and (dash in ["-", "−"] or signed?(dash)) and
      Regex.match?(@offset_from_utc, binary_part(text, finish, byte_size(text) - finish))
  end

  defp signed?(dash) do
    Regex.match?(~r/^\s+[-−]$/u, dash)
  end
end
