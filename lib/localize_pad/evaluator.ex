defmodule LocalizePad.Evaluator do
  @moduledoc """
  Evaluates a `LocalizePad.Parser` AST to a value.

  ## The value lattice, so far

  M1 covers two kinds: plain numbers and `Localize.Unit` quantities.
  Percentages, money, rates and temporal values join them in later milestones,
  and each will widen the arithmetic tables below rather than replace them.

  ## Units are values, not annotations

  Because the parser treats a unit as an operand meaning "one of these",
  `3 meters` arrives as `3 × meter` and the multiplication does the work of
  building the quantity. Compound units fall out of the same rule: `m/s` is a
  division of two quantities, and `Localize.Unit.Math` produces
  `meter-per-second` without this module knowing anything about compound
  naming.

  ## Nothing raises

  This runs on the render path of a live document. Every clause returns
  `{:ok, value}` or `{:error, reason}`; a line that cannot be evaluated shows
  no answer, and never takes the sheet down with it. That includes arithmetic
  that is meaningless rather than merely wrong — adding seconds to metres, or
  dividing by zero.

  """

  alias Localize.Unit
  alias Localize.Unit.Math
  alias LocalizePad.{Finance, Inversion, Parser, Percentage, Rate, SalesTax, Sky, Temporal}
  alias LocalizePad.Temporal.{Calendars, Moment, Recurrence, Uncertain, Window, Workdays, Zones}

  # `Decimal` is in the lattice even though nothing in M1 produces one: the
  # number scanner can be asked for decimals, `Localize.Unit` values may carry
  # them, and money will bring them in as a matter of course. Declaring it now
  # keeps the defensive clauses below reachable — the alternative, a narrower
  # type, makes dialyzer prune them as dead and a stray Decimal then raises on
  # the render path.
  # A time in a place, on the day the sheet is read or on one it names.
  defguardp is_zoned(value) when is_struct(value, DateTime) or is_struct(value, Moment)

  # What a length of time can be multiplied by.
  defguardp is_factor(value)
            when is_number(value) or is_struct(value, Rate) or is_struct(value, Percentage)

  # Two times, at least one of them in a place.
  defguardp is_between_zones(from, to)
            when (is_zoned(from) and (is_zoned(to) or is_struct(to, Tempo))) or
                   (is_struct(from, Tempo) and is_zoned(to))

  @type value ::
          number()
          | Decimal.t()
          | Unit.t()
          # One quantity written in more than one unit, which is how CLDR
          # answers `1.8 m in local units` for a reader who measures a height
          # in feet and inches.
          | [Unit.t()]
          | Tempo.t()
          | Tempo.Duration.t()
          | Localize.Duration.t()
          | DateTime.t()
          | Moment.t()
          | Zones.t()
          | Percentage.t()
          | Money.t()
          # Conversion targets rather than quantities: the `EUR` in
          # `10 USD in EUR`, and the `€/month` in `€30/day in €/month`.
          | {:currency, atom()}
          | {:rate_target, atom(), Unit.t()}
          | Rate.t()
          | SalesTax.t()
          | Window.t()
          | boolean()
          | String.t()
          | Date.t()
          | {:calendar, module()}
          # `local units` — a conversion target that names the reader rather
          # than a unit, carrying the tag it was read under.
          | {:preference, LocalizePad.Locales.tag(), atom()}
  @type environment :: %{optional(String.t()) => value()}

  @doc """
  Evaluates an AST.

  ### Arguments

  * `ast` - the tree produced by `LocalizePad.Parser.parse/2`.

  * `environment` - a map of variable name to value. Defaults to `%{}`.

  * `options` - a keyword list of options.

  ### Options

  * `:reference_date` - the day `today` names, and the one a bare time or a
    date without a year is read against. Defaults to `Date.utc_today/0`.

  * `:reference_datetime` - the moment `now` names, on the reader's own clock.
    Defaults to `DateTime.utc_now/0`.

  ### Returns

  * `{:ok, value}` where value is a number or a `t:Localize.Unit.t/0`.

  * `{:error, reason}` when the expression cannot be evaluated — an unbound
    variable, incompatible units, an unknown unit name, or division by zero.

  ### Examples

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("2 + 3", locale: :en)
      iex> {:ok, ast} = LocalizePad.Parser.parse(tokens)
      iex> LocalizePad.Evaluator.eval(ast)
      {:ok, 5}

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("3 meters to feet", locale: :en)
      iex> {:ok, ast} = LocalizePad.Parser.parse(tokens)
      iex> {:ok, result} = LocalizePad.Evaluator.eval(ast)
      iex> result.name
      "foot"

  """
  @spec eval(Parser.ast(), environment(), keyword()) :: {:ok, value()} | {:error, term()}
  def eval(ast, environment \\ %{}, options \\ [])

  def eval({:number, value}, _environment, _options) do
    {:ok, value}
  end

  def eval({:unit, name}, _environment, _options) do
    Unit.new(1, name)
  end

  # Anywhere but as the whole target of a conversion, it is the unit it was.
  def eval({:unit_or_currency, unit, _code}, environment, options) do
    eval({:unit, unit}, environment, options)
  end

  def eval({:temporal, fields}, _environment, options) do
    Temporal.resolve(fields, options)
  end

  def eval({:zone, zone}, _environment, _options) do
    {:ok, zone}
  end

  def eval({:percentage, value}, _environment, _options) do
    {:ok, Percentage.new(value)}
  end

  def eval({:money, money}, _environment, _options) do
    {:ok, money}
  end

  def eval({:currency, code}, _environment, _options) do
    {:ok, {:currency, code}}
  end

  def eval({:tax, tax}, environment, _options) do
    declared_rate(tax, environment)
  end

  def eval({:calendar, calendar}, _environment, _options) do
    {:ok, {:calendar, calendar}}
  end

  def eval({:preference, locale, usage}, _environment, _options) do
    {:ok, {:preference, locale, usage}}
  end

  def eval({:finance, kind, slots}, _environment, _options) do
    Finance.evaluate(kind, slots)
  end

  def eval({:recurrence, rule, from}, _environment, _options) do
    Recurrence.occurrences(rule, from)
  end

  def eval({:workdays, kind, slots}, _environment, options) do
    Workdays.evaluate(kind, slots, options)
  end

  def eval({:sky, event, slots}, _environment, options) do
    Sky.evaluate(event, slots, options)
  end

  def eval({:uncertain, iso}, _environment, _options) do
    Uncertain.resolve(iso)
  end

  def eval({:inversion, kind, slots}, _environment, _options) do
    Inversion.evaluate(kind, slots)
  end

  def eval({:phrase, preposition, left, right}, environment, options) do
    with {:ok, left_value} <- eval(left, environment, options),
         {:ok, right_value} <- eval(right, environment, options) do
      apply_phrase(preposition, left_value, right_value)
    end
  end

  def eval({:variable, name}, environment, _options) do
    case Map.fetch(environment, name) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, {:unbound_variable, name}}
    end
  end

  def eval({:neg, expression}, environment, options) do
    with {:ok, value} <- eval(expression, environment, options) do
      negate(value)
    end
  end

  # `now Chicago` and `now in Chicago`. What `now` resolves to is the reader's
  # clock with the place left off, so the moment itself is taken there.
  def eval({:binary, :mul, {:temporal, {:deictic, :now}}, {:zone, zone}}, _environment, options) do
    now_in(zone, options)
  end

  def eval({:convert, {:temporal, {:deictic, :now}}, {:zone, zone}}, _environment, options) do
    now_in(zone, options)
  end

  # `tomorrow at 9:00 - 17:00` ends on the day it starts, as it does with `to`.
  def eval({:binary, :sub, left, {:temporal, %{hour: _hour} = fields}}, environment, options)
      when not is_map_key(fields, :day) do
    with {:ok, left_value} <- eval(left, environment, options),
         {:ok, right_value} <- eval_end(fields, left_value, options) do
      combine(:sub, left_value, right_value, options)
    end
  end

  def eval({:binary, operator, left, right}, environment, options) do
    with {:ok, left_value} <- eval(left, environment, options),
         {:ok, right_value} <- eval(right, environment, options) do
      combine(operator, left_value, right_value, options)
    end
  end

  # `April 12 to June 15` is one span, and both ends belong to it. Resolved
  # independently each end took the year nearest today, which can be a
  # different year for each: asked on 1 November 2026 the April was 2027, as
  # the nearer one, and the June 2026, so the span ran backwards and was
  # refused. The far end now takes its year from the near one.
  def eval({:convert, expression, {:temporal, fields}}, environment, options) do
    with {:ok, value} <- eval(expression, environment, options),
         {:ok, target_unit} <- eval_end(fields, value, options) do
      convert(value, target_unit, options)
    end
  end

  # `100 USD in pounds` and `5 kg in pounds`. The word is money or a weight, and
  # only what is being converted says which: the line may hold no more than
  # `price in pounds`.
  def eval({:convert, expression, {:unit_or_currency, unit, code}}, environment, options) do
    with {:ok, value} <- eval(expression, environment, options),
         {:ok, target} <- eval(target_for(value, unit, code), environment, options) do
      convert(value, target, options)
    end
  end

  def eval({:convert, expression, target}, environment, options) do
    with {:ok, value} <- eval(expression, environment, options),
         {:ok, target_unit} <- eval(target, environment, options) do
      convert(value, target_unit, options)
    end
  end

  def eval(other, _environment, _options) do
    {:error, {:cannot_evaluate, other}}
  end

  # The near end of a span is whatever the expression evaluated to, which is a
  # date for `April 12 to June 15` and for `April 12 + 3 weeks to June 15`
  # alike. Anything else — a number, a unit, a zone — is no span and the far
  # end is resolved on its own terms, which is also what keeps an ordinary
  # conversion to a date reading as it always did.
  #
  # `tomorrow at 9:00 to 17:00` ends on the day it starts, or on the next where
  # the clock has gone round, as `22:00 to 6:00` does.
  #
  # A time with a zone of its own waits for `Moment.span/2`, which knows what
  # day it is there.
  defp eval_end(%{hour: _hour} = time, %Tempo{} = value, options)
       when not is_map_key(time, :day) and not is_map_key(time, :time_zone) do
    if is_nil(Tempo.hour(value)) or is_nil(Tempo.day(value)) do
      Temporal.resolve(time, options)
    else
      time_after(time, value, options)
    end
  end

  defp eval_end(fields, %Tempo{} = value, options) do
    case Tempo.to_date(value) do
      {:ok, start} -> Temporal.resolve_end(fields, start, options)
      {:error, _coarser} -> Temporal.resolve(fields, options)
    end
  end

  defp eval_end(fields, %Moment{at: at}, options) do
    Temporal.resolve_end(fields, DateTime.to_date(at), options)
  end

  defp eval_end(fields, _value, options) do
    Temporal.resolve(fields, options)
  end

  defp now_in(%Zones{name: zone}, options) do
    options
    |> Keyword.get_lazy(:reference_datetime, &DateTime.utc_now/0)
    |> Moment.shift_zone(zone)
  end

  defp time_after(time, value, options) do
    with {:ok, start} <- Tempo.to_naive_datetime(value),
         {:ok, finish} <- Temporal.resolve(on(time, start), options),
         {:ok, at} <- Tempo.to_naive_datetime(finish) do
      if NaiveDateTime.before?(at, start) do
        Temporal.resolve(on(time, NaiveDateTime.add(start, 1, :day)), options)
      else
        {:ok, finish}
      end
    end
  end

  defp on(time, day) do
    Map.merge(time, %{year: day.year, month: day.month, day: day.day})
  end

  defp target_for(%Money{}, _unit, code) do
    {:currency, code}
  end

  defp target_for(_value, unit, _code) do
    {:unit, unit}
  end

  # ── Negation ────────────────────────────────────────────────────────────

  defp negate(value) when is_number(value), do: {:ok, -value}
  defp negate(%Unit{} = unit), do: {:ok, Math.negate(unit)}

  # Everything else. A date has no negative, and neither has a zone or a
  # currency — but a line can still ask for one, because a hyphen is a minus
  # sign to the tokenizer: `après-demain` arrives here as the negation of a
  # date. This module promises never to raise on the render path, and without
  # this clause that line took the page down.
  defp negate(value), do: {:error, {:cannot_negate, describe(value)}}

  # ── Arithmetic on the reader's day ──────────────────────────────────────

  # The operations that need to know what day it is, because a bare time has
  # none of its own. Every one of them takes the same day, the reader's, so
  # two times set against each other on one line never land a day apart merely
  # because their zones do not agree on the date.
  #
  # `6pm Sydney` reaches here as juxtaposition — the same implicit
  # multiplication that builds `3 meters` — because a zone sits beside a time
  # exactly as a unit sits beside a number.
  defp combine(:mul, %Tempo{} = left, %Zones{} = zone, options) do
    Temporal.in_zone(left, zone, options)
  end

  defp combine(:mul, %Zones{} = zone, %Tempo{} = right, options) do
    Temporal.in_zone(right, zone, options)
  end

  # `January 10 - February 5` is the span *between* two dates, not a
  # subtraction of one instant from another — so the operands run left to
  # right, earlier to later, and the answer is a duration rather than a date.
  #
  # The answer comes back as a `Localize.Duration` rather than Tempo's own,
  # because the two count differently and only one of them is readable: Tempo
  # measures the span exactly, in seconds, while `Localize.Duration` breaks it
  # into calendar components and renders them in the sheet's locale — "26
  # days", "26 Tage". Seconds are the right internal answer and the wrong thing
  # to show someone.
  #
  # Two ends that both give a time are measured to it. Where only one does, the
  # days are counted and the time is no part of them.
  defp combine(:sub, %Tempo{} = left, %Tempo{} = right, options) do
    case span_ends(left, right) do
      {{:ok, from}, {:ok, to}} ->
        span(Localize.Duration.new(from, to), from, to)

      # Time-only values have no date to span across, so they get the
      # clock-time reading instead.
      _not_a_date ->
        clock_span(left, right, options)
    end
  end

  defp combine(:sub, left, right, options) when is_between_zones(left, right) do
    convert(left, right, options)
  end

  defp combine(operator, left, right, _options) do
    apply_operator(operator, left, right)
  end

  # ── Arithmetic ──────────────────────────────────────────────────────────

  # `VAT = 25%` is the only way a sheet gets a rate. There is no configured
  # fallback, because a sheet is shared by URL and has to mean the same thing
  # to whoever opens it, and because a guessed rate answers `$0.00` — which
  # reads like a number rather than like a missing declaration.
  #
  # Only the *rate* is taken from the declaration, never the semantics:
  # `VAT on $300` stays the tax amount, where `25% on $300` is the grossed-up
  # total. Binding the name to a plain percentage would have quietly swapped
  # one for the other, which is what this phrase family exists to prevent.
  defp declared_rate(%SalesTax{name: name} = tax, environment) do
    wanted = String.downcase(name)

    Enum.find_value(environment, {:error, {:undeclared_rate, name}}, fn
      {key, %Percentage{} = rate} ->
        if String.downcase(key) == wanted, do: {:ok, %{tax | rate: rate}}

      _not_a_rate ->
        nil
    end)
  end

  defp apply_operator(:add, left, right) when is_number(left) and is_number(right) do
    {:ok, left + right}
  end

  defp apply_operator(:sub, left, right) when is_number(left) and is_number(right) do
    {:ok, left - right}
  end

  defp apply_operator(:mul, left, right) when is_number(left) and is_number(right) do
    {:ok, left * right}
  end

  defp apply_operator(:div, _left, right) when right == 0 do
    {:error, :division_by_zero}
  end

  defp apply_operator(:div, left, right) when is_number(left) and is_number(right) do
    {:ok, left / right}
  end

  defp apply_operator(:pow, left, right) when is_number(left) and is_number(right) do
    {:ok, power(left, right)}
  end

  # Addition and subtraction need conformable quantities. `Localize.Unit.Math`
  # converts the right operand into the left's unit and reports a
  # `UnitConversionError` when the dimensions disagree, which is exactly the
  # message the user needs.
  defp apply_operator(:add, %Unit{} = left, %Unit{} = right), do: Math.add(left, right)
  defp apply_operator(:sub, %Unit{} = left, %Unit{} = right), do: Math.sub(left, right)

  # A quantity plus a bare number is meaningless — `3 metres + 2` has no
  # answer, and guessing one would be worse than declining.
  defp apply_operator(operator, %Unit{} = left, right)
       when operator in [:add, :sub] and is_number(right) do
    {:error, {:incompatible, left.name, :number}}
  end

  defp apply_operator(operator, left, %Unit{} = right)
       when operator in [:add, :sub] and is_number(left) do
    {:error, {:incompatible, :number, right.name}}
  end

  defp apply_operator(:mul, %Unit{} = left, %Unit{} = right), do: Math.mult(left, right)

  # Multiplication is commutative, but `Math.mult/2` wants the quantity first —
  # and `3 meters` reaches us as `3 × meter`, number first.
  defp apply_operator(:mul, %Unit{} = left, right) when is_number(right) do
    Math.mult(left, right)
  end

  defp apply_operator(:mul, left, %Unit{} = right) when is_number(left) do
    Math.mult(right, left)
  end

  defp apply_operator(:div, %Unit{} = left, %Unit{} = right), do: Math.div(left, right)

  defp apply_operator(:div, %Unit{} = left, right) when is_number(right) do
    Math.div(left, right)
  end

  # A number over a quantity is that number times the quantity's reciprocal:
  # `60 / (1 hour)` is 60 per hour.
  defp apply_operator(:div, left, %Unit{} = right) when is_number(left) do
    with {:ok, inverted} <- Math.invert(right) do
      Math.mult(inverted, left)
    end
  end

  # `m^2` is `m × m`. Only whole, positive powers are supported here; the
  # general case needs dimension arithmetic that arrives with the unit work in
  # a later milestone.
  defp apply_operator(:pow, %Unit{} = left, right) when is_integer(right) and right > 0 do
    Enum.reduce_while(2..right//1, {:ok, left}, fn _step, {:ok, accumulated} ->
      case Math.mult(accumulated, left) do
        {:ok, product} -> {:cont, {:ok, product}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  # ── Money ───────────────────────────────────────────────────────────────

  defp apply_operator(:add, %Money{} = left, %Money{} = right), do: Money.add(left, right)
  defp apply_operator(:sub, %Money{} = left, %Money{} = right), do: Money.sub(left, right)

  defp apply_operator(:mul, %Money{} = left, right) when is_number(right) do
    Money.mult(left, right)
  end

  defp apply_operator(:mul, left, %Money{} = right) when is_number(left) do
    Money.mult(right, left)
  end

  defp apply_operator(:div, %Money{} = left, right) when is_number(right) and right != 0 do
    Money.div(left, right)
  end

  # Money over money is a ratio, and a ratio is a plain number — `$50 / $200`
  # is a quarter, not a quarter of a dollar.
  defp apply_operator(:div, %Money{} = left, %Money{} = right) do
    if Decimal.equal?(right.amount, 0) do
      {:error, :division_by_zero}
    else
      {:ok, Decimal.to_float(Decimal.div(left.amount, right.amount))}
    end
  end

  # A percentage of money keeps the currency, and the rounding rules that go
  # with it: `$300 + 15%` is $345.00.
  defp apply_operator(operator, %Money{} = left, %Percentage{} = right)
       when operator in [:add, :sub] do
    with {:ok, portion} <- Money.mult(left, Percentage.to_decimal(right)) do
      apply_operator(operator, left, portion)
    end
  end

  defp apply_operator(:mul, %Money{} = left, %Percentage{} = right) do
    Money.mult(left, Percentage.to_decimal(right))
  end

  defp apply_operator(:mul, %Percentage{} = left, %Money{} = right) do
    Money.mult(right, Percentage.to_decimal(left))
  end

  # `$300 + VAT` grosses a net price up.
  defp apply_operator(:add, %Money{} = money, %SalesTax{} = tax) do
    Money.mult(money, SalesTax.gross_multiplier(tax))
  end

  # `$300 - VAT` recovers the net price from a gross one, which is division by
  # 1.15 rather than subtraction of 15%. Subtracting would be wrong by the
  # tax on the tax.
  defp apply_operator(:sub, %Money{} = money, %SalesTax{} = tax) do
    Money.div(money, SalesTax.gross_multiplier(tax))
  end

  # ── Rates ───────────────────────────────────────────────────────────────

  # `$99 per week`. Only money needs a rate type; a quantity over a unit is
  # already a compound unit and the unit engine handles it.
  defp apply_operator(:div, %Money{} = left, %Unit{} = right) do
    Rate.new(left, right)
  end

  # `$50/week × 12 weeks` is the whole point of having rates.
  defp apply_operator(:mul, %Rate{} = left, %Unit{} = right), do: Rate.multiply(left, right)
  defp apply_operator(:mul, %Unit{} = left, %Rate{} = right), do: Rate.multiply(right, left)

  defp apply_operator(:add, %Rate{} = left, %Rate{} = right), do: Rate.add(left, right)

  defp apply_operator(:mul, %Rate{} = left, right) when is_number(right) do
    with {:ok, amount} <- Money.mult(left.amount, right) do
      {:ok, %{left | amount: amount}}
    end
  end

  # A currency over a unit is not a value but the *shape* of one: the `€/month`
  # in `€30/day in €/month`. It only ever appears as a conversion target.
  defp apply_operator(:div, {:currency, code}, %Unit{} = right) do
    {:ok, {:rate_target, code, right}}
  end

  # ── Percentages ─────────────────────────────────────────────────────────
  #
  # The rules read oddly in isolation but are exactly what people mean. See
  # the table in `LocalizePad.Percentage`.

  # Two percentages have nothing to be a percentage *of*, so they combine as
  # percentages: `10% + 20%` is 30%.
  defp apply_operator(operator, %Percentage{} = left, %Percentage{} = right)
       when operator in [:add, :sub] do
    combined = plain(operator, left.value, right.value)
    {:ok, Percentage.new(combined)}
  end

  # A bare number in the company of a percentage is read as a proportion, so
  # `30% + 0.4` is 70% rather than 30.4%.
  defp apply_operator(operator, %Percentage{} = left, right)
       when operator in [:add, :sub] and is_number(right) do
    apply_operator(operator, left, Percentage.coerce(right))
  end

  # But a percentage applied *to* something is relative to that something:
  # `200 + 10%` is 220, not 200.1.
  defp apply_operator(operator, left, %Percentage{} = right)
       when operator in [:add, :sub] and is_number(left) do
    {:ok, plain(operator, left, Percentage.of(right, left))}
  end

  # Multiplication and division always yield a plain number, whichever side
  # the percentage is on: `50% × 30` and `30 × 50%` are both 15.
  defp apply_operator(:mul, %Percentage{} = left, right) when is_number(right) do
    {:ok, Percentage.of(left, right)}
  end

  defp apply_operator(:mul, left, %Percentage{} = right) when is_number(left) do
    {:ok, Percentage.of(right, left)}
  end

  defp apply_operator(:mul, %Percentage{} = left, %Percentage{} = right) do
    {:ok, Percentage.new(Percentage.of(left, right.value))}
  end

  defp apply_operator(:div, %Percentage{} = left, right)
       when is_number(right) and right != 0 do
    {:ok, Percentage.new(left.value / right)}
  end

  # A percentage of a quantity keeps the quantity: `100 metres + 15%` is 115
  # metres, and the unit engine does the arithmetic.
  defp apply_operator(operator, %Unit{} = left, %Percentage{} = right)
       when operator in [:add, :sub] do
    with {:ok, portion} <- Math.mult(left, Percentage.to_decimal(right)) do
      apply_operator(operator, left, portion)
    end
  end

  defp apply_operator(:mul, %Unit{} = left, %Percentage{} = right) do
    Math.mult(left, Percentage.to_decimal(right))
  end

  defp apply_operator(:mul, %Percentage{} = left, %Unit{} = right) do
    Math.mult(right, Percentage.to_decimal(left))
  end

  # ── Windows ─────────────────────────────────────────────────────────────

  # `9am to 5pm London and 9am to 5pm New York`. The comparison happens on the
  # underlying instants, so it is correct across zones without this knowing
  # anything about offsets.
  defp apply_operator(:intersect, %Window{} = left, %Window{} = right) do
    {:ok, Window.intersect(left, right)}
  end

  # A window juxtaposed with a zone is that window read in that zone.
  defp apply_operator(:mul, %Window{} = window, %Zones{name: zone}) do
    Window.in_zone(window, zone)
  end

  defp apply_operator(:mul, %Zones{name: zone}, %Window{} = window) do
    Window.in_zone(window, zone)
  end

  # In a sum a window is the time it lasts: `(9am-5pm) * 5`, and the lunch hour
  # taken from a day.
  defp apply_operator(operator, %Window{} = left, %Window{} = right)
       when operator in [:add, :sub] do
    with {:ok, left} <- Window.length(left),
         {:ok, right} <- Window.length(right) do
      apply_operator(operator, left, right)
    end
  end

  defp apply_operator(operator, %Window{} = window, %Unit{} = unit)
       when operator in [:add, :sub] do
    with {:ok, length} <- Window.length(window) do
      apply_operator(operator, length, unit)
    end
  end

  defp apply_operator(operator, %Unit{} = unit, %Window{} = window)
       when operator in [:add, :sub] do
    with {:ok, length} <- Window.length(window) do
      apply_operator(operator, unit, length)
    end
  end

  defp apply_operator(operator, %Window{} = window, factor)
       when operator in [:mul, :div] and is_factor(factor) do
    with {:ok, length} <- Window.length(window) do
      apply_operator(operator, length, factor)
    end
  end

  defp apply_operator(:mul, factor, %Window{} = window) when is_factor(factor) do
    with {:ok, length} <- Window.length(window) do
      apply_operator(:mul, factor, length)
    end
  end

  # ── Zones ───────────────────────────────────────────────────────────────

  # A zone with nothing to anchor it is not a value. `flight to Paris` must
  # stay an ordinary note rather than becoming a clock reading, so this
  # declines rather than inventing "the time in Paris".
  defp apply_operator(_operator, %Zones{}, _right), do: {:error, :bare_zone}
  defp apply_operator(_operator, _left, %Zones{}), do: {:error, :bare_zone}

  # A calendar with nothing to name is not a value either, and for the same
  # reason: `Chinese` and `Indian` are ordinary words.
  defp apply_operator(_operator, {:calendar, _calendar}, _right), do: {:error, :bare_calendar}
  defp apply_operator(_operator, _left, {:calendar, _calendar}), do: {:error, :bare_calendar}

  # ── Temporal arithmetic ─────────────────────────────────────────────────

  # `June 12 + 3 weeks`. The duration arrives as an ordinary unit quantity,
  # because the unit engine already knows what a week is; `Temporal.duration/1`
  # is the only adapter needed.
  defp apply_operator(operator, %Tempo{} = left, %Unit{} = right)
       when operator in [:add, :sub] do
    with {:ok, duration} <- Temporal.duration(right) do
      shift(left, duration, operator)
    end
  end

  # `3 weeks after June 12` reads the other way round, and addition commutes.
  defp apply_operator(:add, %Unit{} = left, %Tempo{} = right) do
    with {:ok, duration} <- Temporal.duration(left) do
      shift(right, duration, :add)
    end
  end

  # `6pm Sydney + 2 hours`, on the clock in Sydney.
  defp apply_operator(operator, left, %Unit{} = right)
       when operator in [:add, :sub] and is_zoned(left) do
    with {:ok, duration} <- Temporal.duration(right) do
      Moment.shift(left, duration, operator)
    end
  end

  defp apply_operator(:add, %Unit{} = left, right) when is_zoned(right) do
    apply_operator(:add, right, left)
  end

  defp apply_operator(operator, left, right) do
    {:error, {:unsupported_operation, operator, describe(left), describe(right)}}
  end

  # `Localize.Duration.new/2` refuses with an `ArgumentError` whose message is
  # written for a developer, in English, and names the dates as `~D` sigils.
  # It refuses for one of two reasons, and both are visible in the operands
  # themselves, so the reason is read from those rather than from the message
  # — which would tie this to Localize's wording and break on a reword.
  defp span({:error, _reason}, from, to) do
    {:error, {:interval, span_reason(from, to)}}
  end

  defp span(result, _from, _to) do
    result
  end

  defp span_ends(left, right) do
    if is_nil(Tempo.hour(left)) or is_nil(Tempo.hour(right)) do
      {Tempo.to_date(left), Tempo.to_date(right)}
    else
      {Tempo.to_naive_datetime(left), Tempo.to_naive_datetime(right)}
    end
  end

  defp span_reason(%{calendar: calendar}, %{calendar: other}) when calendar != other do
    :calendars
  end

  defp span_reason(_from, _to) do
    :order
  end

  # ── Prepositional phrases ───────────────────────────────────────────────
  #
  # `of`, `off` and `on` put the operator first and the amount second, the
  # reverse of `200 + 10%`. The preposition survives into the tree because it
  # distinguishes readings the operands cannot: `VAT on $300` treats $300 as a
  # net price, `VAT of $300` as a gross one.

  # Percentages: `10% of 200` is the portion, `off` and `on` the whole less or
  # plus that portion.
  defp apply_phrase(:of, %Percentage{} = percentage, value) do
    apply_operator(:mul, value, percentage)
  end

  defp apply_phrase(:off, %Percentage{} = percentage, value) do
    apply_operator(:sub, value, percentage)
  end

  defp apply_phrase(:on, %Percentage{} = percentage, value) do
    apply_operator(:add, value, percentage)
  end

  # Sales tax. See `LocalizePad.SalesTax` for why `on` and `of` differ.
  defp apply_phrase(:on, %SalesTax{} = tax, %Money{} = money) do
    apply_operator(:mul, money, tax.rate)
  end

  defp apply_phrase(:off, %SalesTax{} = tax, %Money{} = money) do
    Money.div(money, SalesTax.gross_multiplier(tax))
  end

  defp apply_phrase(:of, %SalesTax{} = tax, %Money{} = money) do
    with {:ok, net} <- Money.div(money, SalesTax.gross_multiplier(tax)) do
      Money.sub(money, net)
    end
  end

  defp apply_phrase(preposition, left, right) do
    {:error, {:unsupported_phrase, preposition, describe(left), describe(right)}}
  end

  # Two clock times bound a span rather than subtracting. Soulver's own
  # documentation concedes the minus sign is ambiguous here — `5pm - 7pm` is
  # read by most people as a range and `5pm - 2pm` as a subtraction — and
  # resolves it by always measuring the gap. So do we: the answer is a
  # duration either way, which is what makes both readings agree.
  #
  # When the second time is earlier on the clock it means the following day,
  # so `4pm to 3am` is eleven hours rather than negative thirteen.
  defp clock_span(left, right, options) do
    case {Temporal.to_time(left), Temporal.to_time(right)} do
      {{:ok, from}, {:ok, to}} -> window(from, to, "Etc/UTC", options)
      _not_a_time -> Tempo.duration(left, right)
    end
  end

  defp window(from, to, zone, options) do
    date = Keyword.get_lazy(options, :reference_date, &Date.utc_today/0)

    Window.new(from, to, zone: zone, date: date)
  end

  defp shift(%Tempo{} = tempo, duration, :add) do
    Tempo.shift(tempo, duration)
  end

  defp shift(%Tempo{} = tempo, duration, :sub) do
    Tempo.shift(tempo, Tempo.Duration.negate(duration))
  end

  defp plain(:add, left, right), do: left + right
  defp plain(:sub, left, right), do: left - right

  defp power(base, exponent) when is_integer(base) and is_integer(exponent) and exponent >= 0 do
    Integer.pow(base, exponent)
  end

  defp power(base, exponent) do
    :math.pow(base, exponent)
  end

  # ── Conversion ──────────────────────────────────────────────────────────

  # `7:30 to 20:45` and `3 March to 30 May` read `to` as a range rather than a
  # conversion — the answer is how much time lies between the two, which is the
  # same thing the minus sign produces for a pair of temporal values.
  defp convert(%Tempo{} = from, %Tempo{} = to, options) do
    combine(:sub, from, to, options)
  end

  # `9am to 5pm London`. The zone reaches the right-hand endpoint first, since
  # juxtaposition binds tighter than `to` — and taking the span's zone from
  # that endpoint is exactly right, because both endpoints are wall-clock
  # readings in the same place.
  defp convert(%Tempo{} = from, %DateTime{} = to, options) do
    case Temporal.to_time(from) do
      {:ok, time} -> window(time, DateTime.to_time(to), to.time_zone, options)
      :error -> Moment.span(from, to)
    end
  end

  defp convert(from, to, _options) when is_between_zones(from, to) do
    Moment.span(from, to)
  end

  defp convert(source, target, _options) do
    convert(source, target)
  end

  defp convert(%Unit{} = source, %Unit{} = target) do
    Unit.convert(source, target.name)
  end

  # `42 km in local units`. The target is not a unit but a question — what does
  # a reader here measure this in? — and CLDR answers it from the territory:
  # `en-AU` keeps kilometres, `en-US` gets miles, `en-GB` gets miles but keeps
  # Celsius. This is the one conversion whose answer depends on who is asking,
  # which is why it needs the whole language tag and not just a language.
  #
  # The answer can be more than one unit. A height that is 180 cm to an
  # Australian is 5 foot 10.87 inches to an American, and CLDR says so by
  # returning both parts — so the list is kept rather than flattened to its
  # first element, and `LocalizePad.Value` renders it.
  # `200 EUR in preferred currency`. The territory decides which, exactly as it
  # decides whether a distance is miles — and the rate comes from the exchange
  # service, so a line asking this before any rates arrive is refused rather
  # than answered with a stale or invented number.
  defp convert(%Money{} = money, {:preference, locale, :currency}) do
    with {:ok, currency} <- Localize.Currency.currency_from_locale(locale) do
      convert(money, {:currency, currency})
    end
  end

  defp convert(%Unit{} = source, {:preference, locale, usage}) do
    case Localize.Unit.localize(source, locale: locale, usage: usage) do
      {:ok, [single]} -> {:ok, single}
      {:ok, parts} when is_list(parts) -> {:ok, parts}
      {:error, _reason} -> {:error, :no_local_unit}
    end
  end

  # `2026-06-15 in Hebrew`. A date is a position in time and a calendar is one
  # way of naming it; this asks for the other name.
  defp convert(%Tempo{} = tempo, {:calendar, calendar}) do
    with {:ok, date} <- Tempo.to_date(tempo) do
      Calendars.convert(date, calendar)
    end
  end

  # `6pm Sydney in Chicago` — the source is already anchored to a zone, so this
  # is the shift to the target one.
  defp convert(moment, %Zones{name: name}) when is_zoned(moment) do
    Moment.shift_zone(moment, name)
  end

  defp convert(%Moment{at: at}, {:calendar, calendar}) do
    Calendars.convert(DateTime.to_date(at), calendar)
  end

  # `100 USD in dollars` asks for what it already has, which needs no rate.
  defp convert(%Money{currency: code} = money, {:currency, code}) do
    {:ok, money}
  end

  # `10 USD in EUR`. Exchange rates are fetched by `Money.ExchangeRates`, which
  # needs an Open Exchange Rates app id; without one the retriever has no rates
  # and this reports that rather than inventing a number.
  defp convert(%Money{} = money, {:currency, code}) do
    # Money reports every failure as `{:error, {exception_module, message}}`,
    # so there is no second error shape to handle.
    case Money.to_currency(money, code) do
      {:ok, converted} -> {:ok, converted}
      {:error, {_module, _message}} -> {:error, {:no_exchange_rate, money.currency, code}}
    end
  end

  # `$30/day in month` and `€30/day in €/month` both ask for the same thing.
  defp convert(%Rate{} = rate, %Unit{} = target), do: Rate.convert(rate, target)

  defp convert(%Rate{} = rate, {:rate_target, _code, target}) do
    Rate.convert(rate, target)
  end

  # A bare time with no source zone cannot be converted — `6pm in Chicago`
  # leaves out where 6pm *is*, and guessing the sheet's own zone would be a
  # different answer for every reader.
  defp convert(%Tempo{}, %Zones{}) do
    {:error, :zone_without_source}
  end

  # Converting a bare number has no meaning yet. `20% as decimal` and
  # `$100 as number` are phrase forms that arrive with the percentage and money
  # work; until then this declines rather than inventing a reading.
  defp convert(source, target) do
    {:error, {:cannot_convert, describe(source), describe(target)}}
  end

  defp describe(%Unit{} = unit), do: unit.name
  defp describe(%Tempo{}), do: :temporal
  defp describe(%Tempo.Duration{}), do: :duration
  defp describe(%Localize.Duration{}), do: :duration
  defp describe(%Zones{name: name}), do: name
  defp describe(%DateTime{}), do: :zoned_time
  defp describe(%Moment{}), do: :zoned_time
  defp describe(%Percentage{}), do: :percentage
  defp describe(%Money{currency: code}), do: code
  defp describe(%Rate{}), do: :rate
  defp describe(%Window{}), do: :window
  defp describe(%SalesTax{name: name}), do: name
  defp describe(value) when is_number(value), do: :number
  defp describe(other), do: other
end
