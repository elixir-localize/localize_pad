defmodule LocalizePad.Temporal.Workdays do
  @moduledoc """
  Working-day arithmetic, using the working week of the reader's own territory.

  ## The localization point, made temporally

  Soulver defines a workday as Monday to Friday. That is true in most of the
  world and wrong in a great deal of it: Saudi Arabia works Sunday to Thursday,
  Iran Saturday to Wednesday. CLDR knows every territory's working week, Tempo
  reads it, and the territory comes from the sheet's own locale — so
  `is Friday a workday` answers *yes* for a reader in `en-US` and *no* for one
  in `ar-SA`, with nothing configured.

  This is the clearest single case of the two halves of the product being the
  same thing: a temporal feature that is only correct because it is localized.

  ## Phrases

      December 24, 2026 + 2 workdays        the date, skipping weekends
      workdays from April 12 to June 15     how many there are between
      is Friday a workday                   yes or no
      day of the week on January 24, 1984   the weekday's name

  ## What is not here yet

  Public holidays. Tempo reads them from an `.ics` feed and its holidays guide
  routes officeholidays.com through the same import used for calendars, but
  that is a network dependency and a cache, and it belongs with the `.ics` work
  rather than smuggled in here. Until then a workday is a non-weekend day.

  """

  alias LocalizePad.{Lexicon, Temporal, Token}
  alias Tempo.IntervalEndpointsError

  @type node_type :: {:workdays, atom(), map()}

  @doc """
  Recognises a workday phrase.

  ### Arguments

  * `tokens` - the tokens for one line.

  * `options` - a keyword list of options.

  ### Options

  * `:locale` - the locale whose territory supplies the working week.
    Defaults to `Localize.get_locale/0`.

  ### Returns

  * `{:ok, {:workdays, kind, slots}}` when the line asks a workday question.

  * `:error` otherwise.

  """
  @spec match([Token.t()], keyword()) :: {:ok, node_type()} | :error
  def match(tokens, options \\ []) when is_list(tokens) do
    locale = Keyword.get_lazy(options, :locale, &Localize.get_locale/0)
    words = Enum.map(tokens, &String.downcase(&1.source))
    dates = Enum.filter(tokens, &(&1.kind == :temporal))

    cond do
      Lexicon.day_of_week?(words, lexicon_locale(locale)) and dates != [] ->
        {:ok,
         {:workdays, :day_of_week,
          %{date: hd(dates).value, territory: territory(locale), locale: locale}}}

      not mentions_workdays?(words, lexicon_locale(locale)) ->
        :error

      # `every workday until June` names a series of days; this module answers
      # questions about one day somebody named. Both read the same words, and
      # this one was asked first, so it took the line and answered
      # `:not_a_day` — June being a month — where the reader had asked how
      # often, not whether.
      #
      # The marker is the whole difference: `workday until June` is still
      # this module's, oddly phrased as it is, because nothing in it says how
      # often.
      Enum.any?(words, &Lexicon.every?(&1, lexicon_locale(locale))) ->
        :error

      true ->
        build(words, tokens, dates, territory(locale), locale)
    end
  end

  defp build(words, tokens, dates, territory, locale) do
    count = find_count(tokens)

    cond do
      # `workdays from April 12 to June 15` — how many there are between.
      length(dates) >= 2 ->
        {:ok,
         {:workdays, :between,
          %{
            from: hd(dates).value,
            to: dates |> Enum.at(1) |> Map.fetch!(:value),
            territory: territory,
            locale: locale
          }}}

      # `December 24 + 2 workdays` — the date that many working days on.
      dates != [] and count ->
        {:ok,
         {:workdays, :shift,
          %{
            date: hd(dates).value,
            count: signed(count, words, lexicon_locale(locale)),
            territory: territory,
            locale: locale
          }}}

      # `is Friday a workday` — yes or no.
      dates != [] ->
        {:ok,
         {:workdays, :workday?, %{date: hd(dates).value, territory: territory, locale: locale}}}

      true ->
        :error
    end
  end

  # `2 workdays before` counts backwards, and so does `2 Werktage vor` — the
  # direction words are already roles in the lexicon, so this asks it rather
  # than keeping a second English-only list.
  defp signed(count, words, locale) do
    if Enum.any?(words, &(Lexicon.role(&1, locale) == {:ok, :before})) do
      -count
    else
      count
    end
  end

  defp mentions_workdays?(words, locale) do
    Enum.any?(words, &Lexicon.weekday?(&1, locale))
  end

  # The lexicon is keyed by language, so a regional tag reads its parent's
  # vocabulary rather than falling all the way back to English.
  defp lexicon_locale(locale) do
    case Localize.validate_locale(locale) do
      {:ok, tag} -> String.to_existing_atom(to_string(tag.language))
      {:error, _reason} -> :en
    end
  rescue
    ArgumentError -> :en
  end

  defp find_count(tokens) do
    Enum.find_value(tokens, fn token ->
      if token.kind in [:number, :ordinal] and is_integer(token.value), do: token.value
    end)
  end

  # The working week follows the reader, not the author of this file.
  defp territory(locale) do
    case Localize.Territory.territory_from_locale(locale) do
      {:ok, territory} -> territory
      _other -> :"001"
    end
  end

  @doc """
  Evaluates a matched workday phrase.

  ### Arguments

  * `kind` - the question, from `match/2`.

  * `slots` - the dates, count and territory.

  ### Returns

  * `{:ok, value}` — a `Tempo` date, an integer count, a boolean, or a
    localized weekday name.

  * `{:error, reason}` when the dates cannot be resolved.

  """
  @spec evaluate(atom(), map(), keyword()) :: {:ok, term()} | {:error, term()}
  def evaluate(kind, slots, options \\ [])

  def evaluate(:shift, slots, options) do
    with {:ok, date} <- resolve(slots.date, options) do
      Tempo.add_workdays(date, slots.count, slots.territory)
    end
  end

  def evaluate(:between, slots, options) do
    with {:ok, from} <- resolve(slots.from, options),
         {:ok, to} <- resolve_end(slots.to, from, options),
         {:ok, interval} <- interval(from, to) do
      Tempo.count_workdays(interval, slots.territory)
    end
  end

  def evaluate(:workday?, slots, options) do
    with {:ok, date} <- resolve(slots.date, options) do
      {:ok, Tempo.workday?(date, slots.territory)}
    end
  end

  def evaluate(:day_of_week, slots, options) do
    with {:ok, tempo} <- resolve(slots.date, options),
         {:ok, date} <- Tempo.to_date(tempo) do
      Localize.Calendar.localize(date, :day_of_week, locale: slots.locale)
    end
  end

  # Tempo's own error names both endpoints as `~o` sigils, which the reader
  # neither wrote nor can read. Only the reason is theirs to act on, so that
  # is what travels on as the line's error.
  defp interval(from, to) do
    retag(Tempo.Interval.new(from: from, to: to))
  end

  defp retag({:error, %IntervalEndpointsError{reason: reason}}) do
    {:error, {:interval, reason}}
  end

  defp retag(result) do
    result
  end

  defp resolve(fields, options) do
    with {:ok, resolved} <-
           fields
           |> Temporal.without_zone()
           |> Temporal.resolve(Keyword.take(options, [:reference_date])) do
      day(resolved)
    end
  end

  # The far end of a span belongs to the span: `workdays from April 12 to June
  # 15` is one question, and completing each end against today independently
  # put them in different years and left the span inverted.
  defp resolve_end(fields, from, options) do
    with {:ok, start} <- Tempo.to_date(from),
         {:ok, resolved} <-
           Temporal.resolve_end(
             Temporal.without_zone(fields),
             start,
             Keyword.take(options, [:reference_date])
           ) do
      day(resolved)
    end
  end

  # Every question in this module is about a *day*, and the resolver will
  # happily return something coarser: `is August 2026 a workday` resolves to a
  # month, and Tempo raises `ArgumentError` rather than returning an error
  # when asked whether a month is a weekend. That is a crash on the render
  # path from a line somebody could plausibly type, so the coarser value is
  # turned back into a refusal here.
  #
  # Checked by asking Tempo to produce a date rather than by inspecting the
  # resolved shape, so this keeps agreeing with Tempo about what a day is.
  defp day(resolved) do
    case Tempo.to_date(resolved) do
      {:ok, _date} -> {:ok, resolved}
      {:error, _reason} -> {:error, :not_a_day}
    end
  end
end
