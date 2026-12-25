defmodule LocalizePad.Temporal.TimeRange do
  @moduledoc false

  # Finds the ranges in a line, `9:00-17:00` and `9-5pm`.
  #
  # ## The dash
  #
  # ISO 8601 writes an offset from UTC the way everybody else writes a range,
  # so the parser reads `9:00-17:00` as nine o'clock, seventeen hours behind
  # UTC. An offset is written after a date in ISO 8601's own form, or with a
  # space before its sign and none after it, `18:00 -05:00`, or after the name
  # of what it is an offset from, `9:00 GMT-05:00`. Any other dash between two
  # times is a range.
  #
  # ## The bare hour
  #
  # A number is an hour only where the other end of the range is a time, so
  # `9-5pm` is a range and `9-5` is four. Where one end says which half of the
  # day it is in, the other is in the half that makes the range the shorter:
  # `9-5pm` starts in the morning and `2-5pm` in the afternoon.
  #
  # `17h` is an hour of the day to some and a length of time to others, so a
  # range needs more of it: see `joined?/3`.

  alias LocalizePad.Almanac.{HourMarkers, Months}
  alias LocalizePad.Almanac.Units, as: UnitNames
  alias LocalizePad.{Lexicon, Locales, Units}

  # An hour, its minutes, and the word after it. `時間` is a length of time and
  # `時半` is half past, so neither is the word for an hour. A comma belongs to a
  # number, `9,5`, unless it is between two times, `12:00,13:00`.
  @time "(午[前後])?\\s?([0-9]{1,2})((?::[0-9]{2}){0,2})(?![\\p{N}:]|[.,]\\d(?!\\d?:\\d))(?:\\s?([ap]\\.?\\s?m\\b\\.?|時(?![\\d間半])|\\p{L}+))?"

  @range Regex.compile!(
           "(?<![\\p{N}:.])(?<!(?<!:\\d\\d),)#{@time}(\\s*[-–—−~〜～]\\s*|\\s+\\p{L}+\\s+)(?=#{@time})",
           "iu"
         )

  # What an offset looks like. None is further behind UTC than eleven hours,
  # but for one that is kept only on ships.
  @offset ~r/^(?:0\d|1[01])(?::[0-5]\d)?(?![\p{N}:])/u

  @offset_from_utc ~r/^(?:0?\d|1[0-2])(?::[0-5]\d)?(?![\p{N}:])/u

  @utc ["gmt", "utc"]

  @iso_date ~r/\d{4}-\d\d-\d\d[T\s]$/

  # What a number that opens a range may follow: nothing, a space, a bracket,
  # or a character of a language written without spaces.
  @opens ~r/(?:^|[\s(（「、。]|[\p{Han}\p{Hiragana}\p{Katakana}])$/u

  # And what it may not: the sum it belongs to, or the month it is a day of.
  @part_of_a_sum ~r/(?:[-+*\/×÷^−]\s*|[年月]\s*)$/u

  @last_word ~r/(\p{L}+)\.?\s+$/u

  # What makes a number after a range an amount of something else.
  @measured ~r/^\s*[%°*\/×÷^\p{Sc}]/u

  @halves %{"am" => :am, "pm" => :pm, "午前" => :am, "午後" => :pm}

  # A dash that is not also a minus sign.
  @typographic ["–", "—", "~", "〜", "～"]

  @minutes_in_a_day 1440

  # `9-17h` is a range where `2-3h` is a guess at how long something takes, and
  # it is the afternoon that tells them apart.
  @afternoon 13

  @type span :: {non_neg_integer(), pos_integer()}

  @typedoc """
  The ranges of a line.

  * `:between` is where each dash or word is that joins two times.

  * `:hours` are the numbers that are hours, as the scanner's claims.

  * `:turned` is the hour each time is at, by where it stands, for one in the
    other half of the day than it says.

  """
  @type t :: %{
          between: [span()],
          hours: [{:temporal, map(), String.t(), non_neg_integer(), pos_integer()}],
          turned: %{non_neg_integer() => 0..23}
        }

  @doc false
  @spec find(String.t(), Locales.locale()) :: t()
  def find(text, locale) do
    ranges =
      @range
      |> Regex.scan(text, return: :index)
      |> Enum.map(&range(&1, text, locale))
      |> Enum.filter(&range?(&1, text, locale))
      |> Enum.map(&turn/1)

    ends = Enum.flat_map(ranges, fn range -> [range.from, range.to] end)
    {hours, times} = Enum.split_with(ends, &unread?/1)

    %{
      between: Enum.map(ranges, & &1.between),
      hours: hours |> Enum.map(&claim(&1, text)) |> Enum.uniq(),
      turned: for(time <- times, time.turned?, into: %{}, do: {time.start, time.hour})
    }
  end

  @doc false
  @spec typographic?(String.t()) :: boolean()
  def typographic?(source) do
    source in @typographic
  end

  # The parser reads a time, but not a number on its own nor midnight written
  # as the end of the day, `24:00`.
  defp unread?(%{kind: kind, hour: hour}) do
    kind != :time or hour == 24
  end

  # A group that matched nothing at the end of the pattern is left out of what
  # it returns.
  defp range([_whole | groups], text, locale) do
    groups = groups ++ List.duplicate({-1, 0}, 9 - length(groups))
    {from, [between | to]} = Enum.split(groups, 4)

    %{from: time(from, text, locale), between: between, to: time(to, text, locale)}
  end

  defp time([prefix, hour, minutes, word], text, locale) do
    written = slice(text, hour)
    word_text = slice(text, word)
    kind = kind(slice(text, minutes), word_text, locale)
    half = half(slice(text, prefix)) || half(word_text)

    %{
      kind: kind,
      hour: hour(String.to_integer(written), half),
      minutes: minutes(slice(text, minutes)),
      word: word_text,
      start: start(prefix, hour),
      finish: finish(kind, hour, minutes, word),
      half: half,
      turned?: false,
      # `09:00` and `17` are on a clock of twenty-four hours already.
      turns?: not String.starts_with?(written, "0") and String.to_integer(written) <= 12
    }
  end

  # An hour ends with the word that says it is one, and after its minutes or
  # its last digit where it has none.
  defp finish(:bare, {start, length}, _no_minutes, _word) do
    start + length
  end

  defp finish(_kind, _hour, {start, length}, _word) when length > 0 do
    start + length
  end

  defp finish(_kind, _hour, _no_minutes, {start, length}) do
    start + length
  end

  defp start({_start, 0}, {digits, _length}) do
    digits
  end

  defp start({start, _length}, _hour) do
    start
  end

  defp hour(hour, :pm) when hour < 12 do
    hour + 12
  end

  defp hour(12, :am) do
    0
  end

  defp hour(hour, _half) do
    hour
  end

  defp minutes("") do
    0
  end

  defp minutes(<<":", minutes::binary-size(2), _seconds::binary>>) do
    String.to_integer(minutes)
  end

  defp kind("", "", _locale) do
    :bare
  end

  defp kind("", "h", _locale) do
    :hours
  end

  defp kind("", word, locale) do
    if half(word) || word in HourMarkers.words(locale) do
      :time
    else
      :bare
    end
  end

  defp kind(_minutes, _word, _locale) do
    :time
  end

  # Which half of the day a word says.
  defp half(word) do
    letters = String.replace(word, ~r/[.\s]/u, "")

    Map.get(@halves, String.downcase(letters))
  end

  defp range?(%{from: from, between: between, to: to} = range, text, locale) do
    between = slice(text, between)

    from.hour <= 24 and to.hour <= 24 and
      between?(between, locale) and
      joined?({from.kind, to.kind}, range, between) and
      opens?(from, text, locale) and
      closes?(to, text, locale) and
      not offset?(range, between, text)
  end

  defp between?(between, locale) do
    word = String.trim(between)

    dash?(word) or String.downcase(word) in Lexicon.until(locale)
  end

  defp dash?(word) do
    typographic?(word) or word in ["-", "−"]
  end

  # `9h-17h` is a range, and `17h-9h` and `8h - 10h` are what is left of one
  # length of time after another. `18:00 - 2h` is an earlier time.
  defp joined?({:bare, :bare}, _range, _between) do
    false
  end

  defp joined?({:hours, :hours}, range, between) do
    not minus?(between) or
      (range.from.hour < range.to.hour and not spaced_minus?(between))
  end

  defp joined?({from, to}, range, between) when :bare in [from, to] and :hours in [from, to] do
    range.to.hour >= @afternoon and not spaced_minus?(between)
  end

  defp joined?({from, to}, _range, between) when :hours in [from, to] do
    not minus?(between)
  end

  defp joined?(_kinds, _range, _between) do
    true
  end

  # A number that opens a range is not a day of the month or part of a sum.
  defp opens?(%{kind: :time}, _text, _locale) do
    true
  end

  defp opens?(%{word: word, kind: :bare}, _text, _locale) when word != "" do
    false
  end

  defp opens?(%{start: start}, text, locale) do
    before = binary_part(text, 0, start)

    Regex.match?(@opens, before) and not Regex.match?(@part_of_a_sum, before) and
      not after_month?(Regex.run(@last_word, before), locale)
  end

  defp after_month?([_all, word], locale) do
    match?({:ok, _month}, Months.resolve(word, locale))
  end

  defp after_month?(nil, _locale) do
    false
  end

  # Nor is the one that closes it an amount of something, or a day.
  defp closes?(%{kind: :bare, word: word, finish: finish}, text, locale) do
    not Regex.match?(@measured, after_byte(text, finish)) and
      not match?({:ok, _month}, Months.resolve(word, locale)) and
      not measure?(word, locale)
  end

  defp closes?(_time, _text, _locale) do
    true
  end

  defp measure?("", _locale) do
    false
  end

  defp measure?(word, locale) do
    Lexicon.role(word, locale) == :error and not Units.everyday?(word) and
      (match?({:ok, _unit}, Unity.Aliases.resolve(word)) or
         match?({:ok, _unit}, UnitNames.resolve(word, locale)) or word =~ ~r/^(?:時|st|nd|rd|th)/u)
  end

  # An offset has two digits where it has no minutes, except after `GMT`.
  defp offset?(%{from: %{kind: :time} = from, to: %{half: nil}} = range, between, text) do
    {start, length} = range.between
    rest = after_byte(text, start + length)
    signed? = Regex.match?(~r/^\s+[-−]$/u, between)
    minus? = between in ["-", "−"]
    iso? = minus? and Regex.match?(@iso_date, binary_part(text, 0, from.start))

    cond do
      not (signed? or minus?) -> false
      String.downcase(from.word) in @utc -> Regex.match?(@offset_from_utc, rest)
      signed? or iso? -> Regex.match?(@offset, rest)
      true -> false
    end
  end

  defp offset?(_range, _between, _text) do
    false
  end

  # Where one end says which half of the day it is in, the other is in the
  # half that makes the range the shorter. An end with a word of its own, such
  # as the place it is in, is left as it is written.
  defp turn(%{from: %{half: nil, turns?: true, word: ""} = from, to: %{half: half} = to} = range)
       when not is_nil(half) do
    %{range | from: turn(from, minutes_between(from, to))}
  end

  defp turn(%{from: %{half: half} = from, to: %{half: nil, turns?: true} = to} = range)
       when not is_nil(half) do
    %{range | to: turn(to, minutes_between(from, to))}
  end

  defp turn(range) do
    range
  end

  defp turn(time, minutes) when minutes == 0 or minutes > div(@minutes_in_a_day, 2) do
    %{time | hour: rem(time.hour + 12, 24), turned?: true}
  end

  defp turn(time, _minutes) do
    time
  end

  defp minutes_between(from, to) do
    Integer.mod((to.hour - from.hour) * 60 + to.minutes - from.minutes, @minutes_in_a_day)
  end

  defp claim(%{hour: hour, start: start, finish: finish}, text) do
    {:temporal, %{hour: rem(hour, 24)}, binary_part(text, start, finish - start), start, finish}
  end

  defp minus?(between) do
    String.trim(between) in ["-", "−"]
  end

  defp spaced_minus?(between) do
    Regex.match?(~r/^\s+[-−]\s+$/u, between)
  end

  defp slice(_text, {_start, 0}) do
    ""
  end

  defp slice(text, {start, length}) do
    binary_part(text, start, length)
  end

  defp after_byte(text, position) do
    binary_part(text, position, byte_size(text) - position)
  end
end
