defmodule LocalizePad.Temporal do
  @moduledoc """
  Turns the field maps produced by `LocalizePad.Temporal.Scanner` into `Tempo`
  values, and renders them back out in the sheet's locale.

  ## Why Tempo rather than `Date`

  A notepad has to hold `10 June` (a day with no year), `7:45am` (a time with
  no date), `Q2 2026` (a span of three months) and `2026-06-15T14:30` in the
  same column, and then do arithmetic across them. `Tempo` is one type at any
  resolution, which is exactly that shape; assembling the same behaviour from
  `Date`, `Time`, `NaiveDateTime` and a home-made "which fields are set" flag
  is the thing Tempo exists to avoid.

  ## The missing year

  `10 June` has no year, and the reasonable reading depends on when you are
  reading it. Soulver's rule — and this module's — is *nearest*: in December,
  `January 12` means next January rather than the one ten months gone; in
  early December, `November 1` means five weeks ago rather than eleven months
  hence.

  The reference date is an option so this is testable rather than dependent on
  the day the suite happens to run.

  """

  alias LocalizePad.Temporal.{Moment, Window, Zones}

  @type fields :: map()

  # Field names `Calendrical` produces that map straight onto Tempo
  # components, in coarse-to-fine order. A quarter sits between the year and
  # the month and never arrives beside either of them: `Q4 2026` is the only
  # form the scanner claims, and a bare `Q4` it does not claim at all.
  @components [:year, :quarter, :month, :day, :hour, :minute, :second]

  # The CLDR skeleton each period is rendered with, for a value written to a
  # period rather than to a day. Every locale writes these its own way —
  # `December 2026`, `Dezember 2026`, `2026年12月`; `Q4 2026`, `T4 2026`,
  # `2026/Q4` — so the skeleton goes to Localize and the words come from CLDR.
  #
  # A week is absent on purpose: the week a reader means begins on the day
  # their own locale begins it, Sunday in `en` and Monday in `de`, while a
  # week-precision `Tempo` is the ISO week its calendar defines. Those are
  # different seven days, so a week is an interval rather than a `Tempo`, and
  # the value layer carries no interval yet.
  @period_formats %{year: :y, quarter: :yQQQ, month: :yMMMM}

  @doc """
  Resolves a partial field map into a `Tempo` value.

  ### Arguments

  * `fields` - the map from `Calendrical.parse/2` with `as: :map`, a
    `{:deictic, moment}` tuple naming a day or a period relative to today, or
    a `{:at, day, time}` tuple giving one of those a time of day, or
    a `{:period_day, {period, offset}, day}` tuple naming a day at a position
    inside such a period.

  * `options` - a keyword list of options.

  ### Options

  * `:reference_date` - the date from which "nearest" is measured when the
    year is missing, and the day `today` names. Defaults to
    `Date.utc_today/0`.

  * `:reference_datetime` - the moment `now` names, on the reader's own clock.
    Defaults to `DateTime.utc_now/0`.

  ### Returns

  * `{:ok, tempo}` on success.

  * `{:error, reason}` when the fields describe something not yet supported —
    a week, for instance, whose first day is the reader's locale's to choose
    and not the calendar's — or a day the period it names cannot hold.

  ### Examples

      iex> {:ok, tempo} =
      ...>   LocalizePad.Temporal.resolve(%{year: 2026, month: 6, day: 15})
      iex> Tempo.to_date(tempo)
      {:ok, ~D[2026-06-15]}

      iex> {:ok, tempo} =
      ...>   LocalizePad.Temporal.resolve(%{hour: 7, minute: 45})
      iex> Tempo.hour(tempo)
      7

      iex> {:ok, tempo} =
      ...>   LocalizePad.Temporal.resolve(
      ...>     {:period_day, {:month, 0}, -1},
      ...>     reference_date: ~D[2026-02-14]
      ...>   )
      iex> Tempo.to_date(tempo)
      {:ok, ~D[2026-02-28]}

  """
  @spec resolve(
          fields()
          | {:deictic, LocalizePad.Lexicon.deictic()}
          | {:period_day, {LocalizePad.Lexicon.period(), integer()}, integer()}
          | {:at, day :: tuple(), time :: fields()},
          keyword()
        ) :: {:ok, Tempo.t() | DateTime.t() | Moment.t()} | {:error, term()}
  def resolve(fields, options \\ [])

  # `tomorrow at 6 PM`: the day has to be found before the time can be put on
  # it, and what is left then is a date and time like any other.
  def resolve({:at, day, time}, options) when is_map(time) do
    with {:ok, tempo} <- resolve(day, options),
         {:ok, date} <- Tempo.to_date(tempo) do
      time
      |> Map.merge(%{year: date.year, month: date.month, day: date.day})
      |> resolve(options)
    end
  end

  # `last day of the month`, `first of this year`, `letzter Tag des Quartals`:
  # a day at a position inside a period rather than a period on its own. The
  # position is counted from the period's first day forwards and from its last
  # day backwards, so `last` is the last day whatever the period's length, and
  # `21st day of the year` is the twenty-first of January.
  #
  # The position is bounded by the vocabulary that spells it rather than by
  # the period: nothing reads `100th` as a day anywhere, `100th of June`
  # included, so `100th day of the year` is refused here as it is there.
  def resolve({:period_day, {period, offset}, day}, options) when is_integer(day) do
    reference = Keyword.get_lazy(options, :reference_date, &Date.utc_today/0)

    with {:ok, range} <- period_range(period, offset, reference),
         {:ok, date} <- day_at(range, day) do
      from_date(date)
    end
  end

  # `this month`, `next year`, `le trimestre dernier`: a period named relative
  # to today, which resolves to a value written to that period rather than to
  # a day. The offset is in periods, so a month shifts by one month and a
  # quarter by three.
  def resolve({:deictic, {period, offset}}, options) when is_integer(offset) do
    reference = Keyword.get_lazy(options, :reference_date, &Date.utc_today/0)

    period_from(period, offset, reference)
  end

  # `today` and its neighbours are resolved against the reference date rather
  # than being parsed, since there is nothing in them to parse.
  def resolve({:deictic, moment}, options) do
    reference = Keyword.get_lazy(options, :reference_date, &Date.utc_today/0)

    case moment do
      :today -> from_date(reference)
      :tomorrow -> reference |> Date.add(1) |> from_date()
      :yesterday -> reference |> Date.add(-1) |> from_date()
      # CLDR names these in most locales — `übermorgen`, `après-demain`,
      # 明後日 — and now that the vocabulary is read from it rather than
      # transcribed, they arrive here and mean what they say.
      :day_after_tomorrow -> reference |> Date.add(2) |> from_date()
      :day_before_yesterday -> reference |> Date.add(-2) |> from_date()
      :now -> from_datetime(Keyword.get_lazy(options, :reference_datetime, &DateTime.utc_now/0))
    end
  end

  def resolve(fields, options) when is_map(fields) do
    reference = Keyword.get_lazy(options, :reference_date, &Date.utc_today/0)

    cond do
      Map.has_key?(fields, :week) ->
        {:error, {:unsupported_temporal, :week}}

      # A weekday is a constraint on the day rather than a field of it, and
      # nothing here honours one: `to_components/1` reads the components of a
      # date and a weekday is not among them. Dropping it answered `21st
      # Monday` and `13th Friday` with the bare day — a confident date that
      # may well be a Wednesday — so it is refused instead, which is what a
      # weekday on its own has always done by having no component at all.
      #
      # The forms that do read a weekday never arrive here: `Friday the 13th`
      # and `1st Monday` are recurrences, matched before a date is built.
      Map.has_key?(fields, :day_of_week) ->
        {:error, {:unsupported_temporal, :day_of_week}}

      true ->
        with {:ok, tempo} <- fields |> supply_year(reference) |> to_components() |> build() do
          apply_parsed_zone(tempo, Map.get(fields, :time_zone), options)
        end
    end
  end

  # Counted from the first of the month, where a shift cannot be clamped. The
  # day is discarded either way — a value written to a month carries none — so
  # this changes no answer; it says in the code that the day is not part of
  # the question.
  #
  # A quarter shifts by three months, which lands in the same position of the
  # adjacent quarter whichever of its three months the reference sits in.
  defp period_from(:year, offset, %Date{} = reference) do
    Tempo.new(year: reference.year + offset)
  end

  defp period_from(:month, offset, %Date{} = reference) do
    shifted = shift_months(reference, offset)

    Tempo.new(year: shifted.year, month: shifted.month)
  end

  defp period_from(:quarter, offset, %Date{} = reference) do
    shifted = shift_months(reference, offset * 3)

    Tempo.new(year: shifted.year, quarter: div(shifted.month - 1, 3) + 1)
  end

  defp shift_months(%Date{} = reference, months) do
    reference
    |> Date.beginning_of_month()
    |> Date.shift(month: months)
  end

  # The days the period covers, first to last. A quarter is three months from
  # the one its number names, and a year is twelve from January — both counted
  # from the period's own start rather than from the reference date, so the
  # day the question was asked falls out of the answer.
  defp period_range(:year, offset, %Date{} = reference) do
    bounds(Date.new(reference.year + offset, 1, 1), 12)
  end

  defp period_range(:month, offset, %Date{} = reference) do
    shifted = shift_months(reference, offset)

    bounds({:ok, shifted}, 1)
  end

  defp period_range(:quarter, offset, %Date{} = reference) do
    shifted = shift_months(reference, offset * 3)
    first_month = div(shifted.month - 1, 3) * 3 + 1

    bounds(Date.new(shifted.year, first_month, 1), 3)
  end

  defp bounds({:ok, %Date{} = first}, months) do
    last =
      first
      |> Date.shift(month: months - 1)
      |> Date.end_of_month()

    {:ok, Date.range(first, last)}
  end

  defp bounds({:error, reason}, _months) do
    {:error, reason}
  end

  # Counted from the end for a negative position and from the start for a
  # positive one, and refused where the period is too short to hold it —
  # `31st of February` rather than guessed at as the 28th.
  defp day_at(%Date.Range{last: last}, -1) do
    {:ok, last}
  end

  defp day_at(%Date.Range{first: first, last: last}, day) when day > 0 do
    date = Date.add(first, day - 1)

    if Date.compare(date, last) == :gt do
      {:error, {:no_such_day, day}}
    else
      {:ok, date}
    end
  end

  defp day_at(%Date.Range{}, day) do
    {:error, {:no_such_day, day}}
  end

  @doc """
  Resolves a date standing at the end of a span, against the date it runs from.

  A bare month and day take whichever year puts them on or after the start, so
  both ends of a span belong to the same span rather than each to today.

  ### Arguments

  * `fields` - the temporal fields of the end of the span.

  * `start` - the date the span runs from, as a `t:Date.t/0`.

  * `options` - a keyword list of options.

  ### Options

  * `:reference_date` - the date other bare fields are completed against.
    Defaults to `Date.utc_today/0`.

  ### Returns

  * `{:ok, tempo}` with the year supplied from the start where the end stated
    none, or

  * `{:error, reason}` for the same reasons `resolve/2` refuses.

  ### Example

      iex> {:ok, tempo} =
      ...>   LocalizePad.Temporal.resolve_end(
      ...>     %{calendar: Calendar.ISO, month: 1, day: 5},
      ...>     ~D[2026-12-20]
      ...>   )
      iex> Tempo.to_date(tempo)
      {:ok, ~D[2027-01-05]}

  """
  @spec resolve_end(fields(), Date.t(), keyword()) ::
          {:ok, Tempo.t() | DateTime.t() | Moment.t()} | {:error, term()}
  def resolve_end(fields, start, options \\ [])

  # Each end of a span was completed against today, independently, so the two
  # could land in different years and leave the span inverted: asked on 1
  # November 2026, `workdays from April 12 to June 15` put the April in 2027,
  # as the nearer one, and the June in 2026, and Tempo refused the order.
  #
  # The year that puts the end on or after the start, rather than the year
  # nearest the start, because only the former is always a span: `from June 15
  # to April 12` is the April after that June, where the nearest April is the
  # one before it.
  def resolve_end(%{month: month, day: day} = fields, %Date{} = start, options)
      when not is_map_key(fields, :year) do
    named = day_named(start.year, month, day)

    year =
      if {month, named} < {start.month, start.day} do
        start.year + 1
      else
        start.year
      end

    fields
    |> Map.put(:year, year)
    |> resolve(options)
  end

  # An end that states its own year says what it means, and an end that is not
  # a date in the first place has no year to supply.
  def resolve_end(fields, _start, options) do
    resolve(fields, options)
  end

  # `Calendrical.parse/2` captures a trailing zone string — `7:30am LAX` yields
  # `%{hour: 7, minute: 30, time_zone: "LAX"}` — but leaves it unresolved,
  # since what counts as a zone name is the caller's business. Resolving it
  # here means abbreviations, IANA names and airport codes all arrive by the
  # same route as a city typed on its own.
  defp apply_parsed_zone(tempo, nil, _options), do: {:ok, tempo}

  defp apply_parsed_zone(tempo, zone_string, options) do
    case Zones.resolve(zone_string) do
      {:ok, zone} -> in_zone(tempo, zone, options)
      # An unrecognised zone leaves the time as a plain wall-clock value rather
      # than failing the line — the time is still the time.
      :error -> {:ok, tempo}
    end
  end

  # A date carrying a month but no year is completed with whichever adjacent
  # year puts it closest to the reference date.
  defp supply_year(%{month: month, day: day} = fields, reference)
       when not is_map_key(fields, :year) do
    year =
      [reference.year - 1, reference.year, reference.year + 1]
      |> Enum.filter(&valid_date?(&1, month, day))
      |> Enum.min_by(&distance_from(&1, month, day, reference), fn -> reference.year end)

    Map.put(fields, :year, year)
  end

  defp supply_year(fields, _reference), do: fields

  defp valid_date?(year, month, day) do
    match?({:ok, _date}, Date.new(year, month, day_named(year, month, day)))
  end

  defp distance_from(year, month, day, reference) do
    case Date.new(year, month, day_named(year, month, day)) do
      {:ok, date} -> abs(Date.diff(date, reference))
      {:error, _reason} -> :infinity
    end
  end

  # `last of June` arrives as day -1, counted from the end of the month rather
  # than from its start, which is how the tokenizer hands over a day it cannot
  # settle on its own: February's last day is the 28th in 2027 and the 29th in
  # 2028, so it takes the year.
  #
  # Only the year choice needs the day named. The value itself keeps the -1,
  # because Tempo models the last day of a month directly and resolves it on
  # its own — `~o"2027Y2M-1D"` renders as 28 February and shifts, compares and
  # bounds an interval exactly as the named day does. Naming it here would
  # throw away what the reader actually said for no gain.
  defp day_named(year, month, -1) do
    year
    |> Date.new!(month, 1)
    |> Date.days_in_month()
  end

  defp day_named(_year, _month, day) do
    day
  end

  defp to_components(fields) do
    Enum.flat_map(@components, fn component ->
      case Map.fetch(fields, component) do
        {:ok, value} when is_integer(value) -> [{component, value}]
        _other -> []
      end
    end)
  end

  defp from_date(%Date{} = date) do
    Tempo.new(year: date.year, month: date.month, day: date.day)
  end

  defp from_datetime(%DateTime{} = datetime) do
    Tempo.new(
      year: datetime.year,
      month: datetime.month,
      day: datetime.day,
      hour: datetime.hour,
      minute: datetime.minute
    )
  end

  defp build([]), do: {:error, :no_temporal_fields}

  defp build(components) do
    Tempo.new(components)
  rescue
    # Tempo validates against the calendar and is not supposed to raise here,
    # but this is the render path of a live document.
    exception -> {:error, exception}
  end

  @doc """
  Converts a time-dimensioned quantity into a `Tempo.Duration`.

  `3 weeks` reaches the evaluator as an ordinary `Localize.Unit` quantity,
  because the unit engine already knows what a week is. This is the adapter
  that lets such a quantity act on a date.

  ### Arguments

  * `unit` - a `t:Localize.Unit.t/0`.

  ### Returns

  * `{:ok, duration}` when the unit names a calendar component and its value
    is a whole number.

  * `{:error, reason}` otherwise — `3.5 weeks` has no unambiguous calendar
    meaning, and neither does `3 metres`.

  ### Examples

      iex> {:ok, weeks} = Localize.Unit.new(3, "week")
      iex> {:ok, duration} = LocalizePad.Temporal.duration(weeks)
      iex> to_string(duration)
      "P3W"

  """
  @spec duration(Localize.Unit.t()) :: {:ok, Tempo.Duration.t()} | {:error, term()}
  def duration(%Localize.Unit{name: name, value: value}) do
    with {:ok, component} <- calendar_component(name),
         {:ok, whole} <- whole_number(value) do
      Tempo.Duration.new([{component, whole}])
    end
  end

  def duration(other), do: {:error, {:not_a_duration, other}}

  defp calendar_component(name) when name in ~w(year month week day hour minute second) do
    {:ok, String.to_existing_atom(name)}
  end

  defp calendar_component(name), do: {:error, {:not_a_calendar_unit, name}}

  defp whole_number(value) when is_integer(value), do: {:ok, value}

  defp whole_number(value) when is_float(value) do
    if value == Float.round(value) do
      {:ok, trunc(value)}
    else
      {:error, {:fractional_duration, value}}
    end
  end

  defp whole_number(value), do: {:error, {:fractional_duration, value}}

  @doc """
  Converts a time-only value into an Elixir `Time`.

  `Tempo.to_elixir/1` cannot do this: it routes a value carrying only clock
  fields towards `NaiveDateTime` and fails for want of a date. The individual
  field accessors do work, so this assembles the `Time` from those.

  ### Arguments

  * `tempo` - a `Tempo` value.

  ### Returns

  * `{:ok, time}` when the value carries clock fields and no date.

  * `:error` otherwise — including for a full datetime, which has a date and
    should be treated as one.

  ### Examples

      iex> {:ok, tempo} = LocalizePad.Temporal.resolve(%{hour: 7, minute: 30})
      iex> LocalizePad.Temporal.to_time(tempo)
      {:ok, ~T[07:30:00]}

      iex> {:ok, tempo} = LocalizePad.Temporal.resolve(%{year: 2026, month: 6, day: 15})
      iex> LocalizePad.Temporal.to_time(tempo)
      :error

  """
  @spec to_time(Tempo.t()) :: {:ok, Time.t()} | :error
  def to_time(%Tempo{} = tempo) do
    hour = Tempo.hour(tempo)

    if is_integer(hour) and is_nil(Tempo.year(tempo)) do
      # `Time.new/3` reports its own error shape; this function's contract is
      # the simpler `{:ok, time} | :error`, so narrow it here.
      case Time.new(hour, Tempo.minute(tempo) || 0, Tempo.second(tempo) || 0) do
        {:ok, time} -> {:ok, time}
        {:error, _reason} -> :error
      end
    else
      :error
    end
  end

  def to_time(_other), do: :error

  @doc """
  Anchors a temporal value to a time zone, producing a `DateTime`.

  `6pm Sydney` is a wall-clock time and a place. Turning it into an instant
  needs a date as well, and a bare time has none — so today's date supplies
  one. That is the reading a person means: `6pm Sydney` is today's 6pm there,
  not some abstract 6pm.

  ### Arguments

  * `tempo` - the temporal value.

  * `zone` - a `t:LocalizePad.Temporal.Zones.t/0`.

  * `options` - a keyword list of options.

  ### Options

  * `:reference_date` - the date to anchor a bare time to. Defaults to
    `Date.utc_today/0`.

  ### Returns

  * `{:ok, datetime}` for a time of day,

  * `{:ok, moment}`, a `t:LocalizePad.Temporal.Moment.t/0`, for a time on a day
    the value names, or

  * `{:error, reason}` when the value carries no clock time, or the zone is
    not in the loaded timezone database.

  """
  @spec in_zone(Tempo.t(), Zones.t(), keyword()) ::
          {:ok, DateTime.t() | Moment.t()} | {:error, term()}
  def in_zone(%Tempo{} = tempo, %Zones{name: zone}, options \\ []) do
    reference = Keyword.get_lazy(options, :reference_date, &Date.utc_today/0)

    case to_time(tempo) do
      {:ok, time} -> Window.at(reference, time, zone)
      :error -> moment(tempo, zone)
    end
  end

  defp moment(tempo, zone) do
    with {:ok, time} <- time_on_day(Tempo.hour(tempo), tempo),
         {:ok, date} <- Tempo.to_date(tempo),
         {:ok, datetime} <- Window.at(date, time, zone) do
      {:ok, %Moment{at: datetime}}
    end
  end

  defp time_on_day(hour, tempo) when is_integer(hour) do
    Time.new(hour, Tempo.minute(tempo) || 0, Tempo.second(tempo) || 0)
  end

  defp time_on_day(_no_hour, _tempo) do
    {:error, :not_a_clock_time}
  end

  @doc """
  What a clock and a calendar in the place show, with the place left out.

  ### Arguments

  * `datetime` - a `t:DateTime.t/0`.

  ### Returns

  * `{:ok, tempo}`, to the minute.

  ### Examples

      iex> {:ok, tempo} = LocalizePad.Temporal.wall_clock(~U[2026-06-15 18:00:00Z])
      iex> LocalizePad.Temporal.format(tempo, locale: :de)
      {:ok, "15.06.2026, 18:00"}

  """
  @spec wall_clock(DateTime.t()) :: {:ok, Tempo.t()} | {:error, term()}
  def wall_clock(%DateTime{} = datetime) do
    from_datetime(datetime)
  end

  @doc """
  A date's fields without the time zone written after them.

  A trip that starts `March 3, 2026 18:00 GMT+2` starts on the third, and what
  wants a day has no use for the zone.

  ### Arguments

  * `value` - a temporal token's value, as `resolve/2` takes.

  ### Returns

  * The value, with no time zone.

  ### Examples

      iex> LocalizePad.Temporal.without_zone(%{day: 3, month: 3, time_zone: "+02:00"})
      %{day: 3, month: 3}

  """
  @spec without_zone(term()) :: term()
  def without_zone({:at, day, time}) do
    {:at, day, without_zone(time)}
  end

  def without_zone(fields) when is_map(fields) do
    Map.delete(fields, :time_zone)
  end

  def without_zone(value) do
    value
  end

  @doc """
  Formats a temporal value in the given locale.

  ### Arguments

  * `value` - a `Tempo` value or a `Tempo.Duration`.

  * `options` - a keyword list of options.

  ### Options

  * `:locale` - the locale to format in. Defaults to `Localize.get_locale/0`.

  ### Returns

  * `{:ok, string}` on success, or `{:error, reason}`.

  ### Examples

      iex> {:ok, tempo} = LocalizePad.Temporal.resolve(%{year: 2026, month: 6, day: 15})
      iex> LocalizePad.Temporal.format(tempo, locale: :en)
      {:ok, "June 15, 2026"}

      iex> {:ok, tempo} = LocalizePad.Temporal.resolve(%{year: 2026, month: 6, day: 15})
      iex> LocalizePad.Temporal.format(tempo, locale: :de)
      {:ok, "15. Juni 2026"}

  """
  @spec format(Tempo.t() | Tempo.Duration.t(), keyword()) ::
          {:ok, String.t()} | {:error, term()}
  def format(value, options \\ [])

  def format(%Tempo.Duration{} = duration, _options) do
    {:ok, to_string(duration)}
  end

  def format(%Tempo{} = tempo, options) do
    locale = Keyword.get_lazy(options, :locale, &Localize.get_locale/0)

    # Render through Localize wherever the value maps onto an Elixir type, so
    # the answer follows the locale's own date and time patterns rather than
    # ISO 8601. A value that has no Elixir equivalent — a masked year, an
    # open-ended interval — falls back to its ISO form, which is at least
    # unambiguous.
    #
    # `to_elixir/1` yields `Date`, `Time`, `NaiveDateTime` or `Duration` and
    # never a `DateTime`, so a zoned value arrives here without its zone.
    # Rendering the offset is part of the timezone work.
    case {to_time(tempo), Tempo.to_elixir(tempo)} do
      {{:ok, time}, _elixir} ->
        Localize.Time.to_string(time, locale: locale, format: :short)

      {_no_time, {:ok, %Date{} = date}} ->
        Localize.Date.to_string(date, locale: locale, format: :long)

      {_no_time, {:ok, %NaiveDateTime{} = naive}} ->
        # `:short` for the time, as the time-only branch above asks for. The
        # default is `:medium`, which prints seconds — and `now` answered
        # `10:43:00 AM`, claiming a precision the value does not carry. Tempo 2
        # reaches this branch for values that used to fall through to
        # `format_from_parts/2`, which had always asked for a short time.
        Localize.DateTime.to_string(naive, locale: locale, time_format: :short)

      _other ->
        format_from_parts(tempo, locale)
    end
  end

  def format(other, _options), do: {:error, {:unformattable, other}}

  # `now` is `2026Y8M17DT1H15M`, and Tempo converts it to none of `Date`,
  # `Time` or `NaiveDateTime`: a value resolved to the minute is an interval
  # rather than an instant, which is the whole point of the library. Every part
  # is still there to be read, so read them and supply the second Tempo did not
  # record.
  #
  # Without this the clause below caught it, and `now` was explained rather than
  # formatted — in English, in every locale, because an explanation is prose
  # this application has not translated. `jetzt` answered `August 17, 2026 at
  # 01:15.` on a German sheet.
  #
  # A qualified value is left alone. `circa 2026-08-17` has parts enough to
  # build a datetime from, and rendering it as a plain one would drop the only
  # thing the reader wrote it to say.
  defp format_from_parts(%Tempo{qualifications: nil} = tempo, locale) do
    case naive_date_time(tempo) do
      {:ok, naive} ->
        # `:long` for the date to match a bare `heute`, and `:short` for the
        # time because the value has no seconds — rendering `:00` would claim a
        # precision Tempo never recorded.
        Localize.DateTime.to_string(naive,
          locale: locale,
          date_format: :long,
          time_format: :short
        )

      :error ->
        period(tempo, locale)
    end
  end

  # A masked or qualified value — `156X`, `-0600~` — has no single date to
  # show. Saying what it *is* beats printing its ISO form at someone.
  defp format_from_parts(tempo, _locale) do
    LocalizePad.Temporal.Uncertain.explain(tempo)
  end

  # A value written to a period rather than to a day — `June 2026`, `this
  # month`, `Q4 2026` — has no single date to show either, but it does have
  # the period's own name, which is the answer the reader is after.
  #
  # Until this existed every one of them fell through to `explain/1`, whose
  # prose is written in English for a terminal: `June 2026` answered "A value
  # written to the month: Jun 1 – 30, 2026." on a German sheet as readily as
  # on an English one, and `Juni 2026` and `2026年6月` answered the same.
  #
  # A masked year still explains itself. `the 1560s` is written to the year
  # and has no year to read — `Tempo.year/1` answers `nil` for it — so it
  # falls through, which is right: a decade is not a December.
  defp period(%Tempo{} = tempo, locale) do
    resolution = Tempo.resolution(tempo)

    case period_start(resolution, tempo) do
      {:ok, date} -> period_to_string(resolution, date, locale)
      :error -> LocalizePad.Temporal.Uncertain.explain(tempo)
    end
  end

  defp period_to_string(resolution, %Date{} = date, locale) do
    Localize.Date.to_string(date, locale: locale, format: Map.fetch!(@period_formats, resolution))
  end

  # The first day of the period, which carries everything the skeleton needs:
  # `:y` reads the year off it, `:yMMMM` the month and `:yQQQ` the quarter.
  defp period_start(:year, %Tempo{} = tempo) do
    day_one(Tempo.year(tempo), 1)
  end

  defp period_start(:month, %Tempo{} = tempo) do
    day_one(Tempo.year(tempo), Tempo.month(tempo))
  end

  # A quarter keeps no month of its own — `Tempo.month/1` answers `nil` for
  # `2026Y36M` — so the month is counted from the quarter the value names.
  defp period_start(:quarter, %Tempo{} = tempo) do
    day_one(Tempo.year(tempo), first_month(Tempo.quarter_of_year(tempo)))
  end

  defp period_start(_finer, _tempo) do
    :error
  end

  defp first_month(quarter) when is_integer(quarter) do
    (quarter - 1) * 3 + 1
  end

  defp first_month(_absent) do
    nil
  end

  defp day_one(year, month) when is_integer(year) and is_integer(month) do
    case Date.new(year, month, 1) do
      {:ok, date} -> {:ok, date}
      {:error, _reason} -> :error
    end
  end

  defp day_one(_year, _month) do
    :error
  end

  defp naive_date_time(%Tempo{} = tempo) do
    naive_from_parts(
      Tempo.year(tempo),
      Tempo.month(tempo),
      Tempo.day(tempo),
      Tempo.hour(tempo),
      tempo
    )
  end

  defp naive_from_parts(year, month, day, hour, tempo)
       when is_integer(year) and is_integer(month) and is_integer(day) and is_integer(hour) do
    naive_from_date(
      Date.new(year, month, day),
      Time.new(hour, Tempo.minute(tempo) || 0, Tempo.second(tempo) || 0)
    )
  end

  defp naive_from_parts(_year, _month, _day, _hour, _tempo) do
    :error
  end

  defp naive_from_date({:ok, date}, {:ok, time}) do
    NaiveDateTime.new(date, time)
  end

  defp naive_from_date(_date, _time) do
    :error
  end
end
