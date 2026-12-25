defmodule LocalizePad.Almanac do
  @moduledoc """
  Sunrise, sunset, moonrise, moonset and the phase of the moon.

      sunrise                          where you are, today
      sunset tomorrow
      sunrise tomorrow in Chicago
      moonset on December 24, 2026
      moon phase today

  ## Where the coordinates come from

  Astro answers for a latitude and longitude; a person writes a place name. The
  bridge is the timezone database, which the sheet already speaks: `Chicago` is
  resolved to `America/Chicago` by `LocalizePad.Temporal.Zones`, exactly as it
  is in `6pm Sydney in Chicago`, and IANA's own table gives the coordinates of
  the city each zone is named for.

  That table — `priv/almanac/zone.tab`, public domain, shipped with every copy
  of tzdb — is read at compile time. Its precision is the arc-minute or better,
  which is a few seconds of sunrise, and its city is the city the zone means.
  No geocoder, no network, no API key, and the place vocabulary is CLDR's, so
  `Sonnenaufgang in Tokio` needs no second list of names.

  It also means the answer is in the *right clock*. Sunrise in Chicago is
  reported on Chicago's clock, because the same zone that gave the coordinates
  is passed to Astro as the zone to answer in. A time without its zone would be
  a number to convert rather than an answer.

  ## Where you are, when you do not say

  `sunrise` alone has to mean somewhere. The reader's own timezone is the only
  non-arbitrary answer, and the browser knows it — so the page reports it on
  connect and it arrives here as the `:zone` option. Until it does, and where
  the browser will not say, a line naming no place is refused rather than
  answered for a city chosen by this file.

  ## Why the moon's phase is a sentence

  A phase is an angle: 0° is new, 180° is full, and 274.3° is a number no
  reader wanted. The answer is the name of the phase, the emoji Unicode
  provides for it, and how much of the disc is lit — which is the part people
  are actually asking about when they ask.

  The names are translated and the number is CLDR's, so a German sheet reads
  `Zunehmende Sichel 🌒 · 29 % beleuchtet`.

  ## The words you type are yours too

  `Sonnenaufgang`, `lever du soleil`, `amanecer`, `日の出` — the vocabulary is
  per language and lives with the rest of it in `LocalizePad.Lexicon`. Each
  language reads its own words and no other's, which is the rule the totalling
  words already follow: `Summe` adds a German sheet up and `sum` does not.

  """

  use Localize.Message.Sigils,
    backend: LocalizePad.Gettext,
    sigils: [domain: "answers"]

  alias LocalizePad.Almanac.Cities
  alias LocalizePad.{Lexicon, Name, Temporal, Token}

  @typedoc "The events this module answers for."
  @type event :: :sunrise | :sunset | :moonrise | :moonset | :moon_phase

  @type slots :: %{
          date: term() | nil,
          zone: String.t() | nil,
          locale: Localize.LanguageTag.t() | atom() | binary()
        }

  @type node_type :: {:almanac, event(), slots()}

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
                  {String.trim(zone), LocalizePad.Almanac.Point.parse(point)}
                end)
  # The emoji's sectors, so the name and the picture cannot disagree. Astro
  # picks the emoji by 45° sectors centred on the cardinal phases, which is
  # also where the names belong: a moon 22° past new is still a new moon to
  # look at, and the quarter is a sector rather than an instant nobody's line
  # will land on.
  @phase_names [
    {22.5, :new_moon},
    {67.5, :waxing_crescent},
    {112.5, :first_quarter},
    {157.5, :waxing_gibbous},
    {202.5, :full_moon},
    {247.5, :waning_gibbous},
    {292.5, :last_quarter},
    {337.5, :waning_crescent},
    {360.0, :new_moon}
  ]

  @doc """
  Answers a matched line.

  ### Arguments

  * `event` - the event, from `match/2`.

  * `slots` - the date, zone and locale.

  * `options` - a keyword list of options.

  ### Options

  * `:reference_datetime` - the moment the question is asked. `today` is the
    day it falls on in the place being asked about. Defaults to
    `DateTime.utc_now/0`.

  * `:reference_date` - what `today` means everywhere, when no
    `:reference_datetime` is given.

  ### Returns

  * `{:ok, value}` — a `t:DateTime.t/0` on the place's own clock for a rise or
    a set, and a sentence for a phase.

  * `{:error, {:no_location, event}}` when the line named no place and the
    reader's zone is unknown.

  * `{:error, {:unknown_place, name}}` when the line named a place this cannot
    find. Answering for the reader's own city instead would be a confident
    wrong answer to a question that plainly named somewhere else.

  * `{:error, {:no_event, event}}` when there is no such event that day, which
    is an ordinary fact of high latitudes rather than a failure: the sun does
    not rise in a polar winter, and the moon skips a day roughly monthly
    everywhere.

  """
  @spec evaluate(event(), slots(), keyword()) :: {:ok, term()} | {:error, term()}
  def evaluate(event, slots, options \\ [])

  # A phase is the same phase from everywhere the moon is up, so this is the
  # one question that needs no place. Refusing it for want of a location would
  # be refusing to answer something nobody asked about a location.
  def evaluate(:moon_phase, slots, options) do
    with {:ok, moment} <- instant(slots, options) do
      {:ok, describe_phase(moment, slots.locale)}
    end
  end

  def evaluate(_event, %{zone: {:unknown, place}}, _options) do
    {:error, {:unknown_place, place}}
  end

  def evaluate(event, %{zone: nil}, _options), do: {:error, {:no_location, event}}

  def evaluate(event, slots, options) do
    with {:ok, point} <- place(slots.zone),
         {:ok, date} <- date(slots, options) do
      event
      |> compute(point, date, slots.zone)
      |> report(event)
    end
  end

  defp compute(:sunrise, point, date, zone), do: Astro.sunrise(point, date, time_zone: zone)
  defp compute(:sunset, point, date, zone), do: Astro.sunset(point, date, time_zone: zone)
  defp compute(:moonrise, point, date, zone), do: Astro.moonrise(point, date, time_zone: zone)
  defp compute(:moonset, point, date, zone), do: Astro.moonset(point, date, time_zone: zone)

  # Astro distinguishes a polar night from a moon that stays up all day. The
  # sheet does not: each is the same answer to the reader, which is that the
  # event they asked about does not happen there that day.
  defp report({:ok, %DateTime{} = date_time}, _event), do: {:ok, date_time}
  defp report({:error, _reason}, event), do: {:error, {:no_event, event}}

  defp place(zone) do
    case coordinates(zone) do
      {:ok, point} -> {:ok, point}
      :error -> {:error, {:unknown_location, zone}}
    end
  end

  # `today` is a different day either side of the dateline, so it is read on
  # the clock of the place being asked about rather than on the reader's. It is
  # so whether or not the line says the word: `sunrise in Tokyo` and `sunrise
  # today in Tokyo` are one question.
  defp date(%{date: nil, zone: zone}, options) do
    {:ok, today(zone, options)}
  end

  defp date(%{date: fields, zone: zone}, options) do
    fields
    |> Temporal.resolve(reference_date: today(zone, options))
    |> single_day()
  end

  defp single_day({:ok, resolved}) do
    case Tempo.to_date(resolved) do
      {:ok, date} -> {:ok, date}
      _coarser -> {:error, :not_a_day}
    end
  end

  defp single_day(_unresolved) do
    {:error, :not_a_day}
  end

  defp today(zone, options) do
    case asked_at(options) do
      %DateTime{} = moment -> date_in(moment, zone)
      %Date{} = date -> date
    end
  end

  defp asked_at(options) do
    options[:reference_datetime] || options[:reference_date] || DateTime.utc_now()
  end

  # A phase needs no place, so there may be no zone to read the day in. The
  # moment is on the reader's clock already, and that is the day they mean.
  defp date_in(moment, zone) when is_binary(zone) do
    case DateTime.shift_zone(moment, zone) do
      {:ok, shifted} -> DateTime.to_date(shifted)
      {:error, _reason} -> DateTime.to_date(moment)
    end
  end

  defp date_in(moment, _no_place) do
    DateTime.to_date(moment)
  end

  # A phase asked about today is asked about now — the moon moves half a degree
  # an hour and the reader can see it. A phase asked about a named day has no
  # such instant, so it is read at noon, the middle of the day rather than
  # either edge of it.
  defp instant(%{date: nil}, options) do
    case asked_at(options) do
      %DateTime{} = moment -> DateTime.shift_zone(moment, "Etc/UTC")
      %Date{} = date -> noon(date)
    end
  end

  defp instant(slots, options) do
    with {:ok, date} <- date(slots, options) do
      noon(date)
    end
  end

  # UTC has no ambiguous hour and no gap, so the two other things `DateTime`
  # can say about a wall clock cannot arise here. They are folded into the
  # refusal rather than left to escape as a shape the caller never expects.
  defp noon(date) do
    case DateTime.new(date, ~T[12:00:00], "Etc/UTC") do
      {:ok, date_time} -> {:ok, date_time}
      _other -> {:error, :not_a_day}
    end
  end

  defp describe_phase(moment, locale) do
    angle = Astro.lunar_phase_at(moment)

    phase = phase_name(angle, locale)
    moon = Astro.lunar_phase_emoji(angle)
    lit = lit_percentage(Astro.illuminated_fraction_of_moon_at(moment), locale)

    with_locale(locale, fn -> ~t"#{phase} #{moon} · #{lit} lit" end)
  end

  # A whole name per phase rather than a word assembled from `waxing` and
  # `crescent`. The two halves agree in French and disagree in German, and a
  # file that joins them has decided a grammatical question in a language it
  # was not written in.
  defp phase_name(phase, locale) do
    {_ceiling, name} = Enum.find(@phase_names, fn {ceiling, _name} -> phase < ceiling end)

    with_locale(locale, fn -> phase_message(name) end)
  end

  defp phase_message(:new_moon), do: ~t"New moon"
  defp phase_message(:waxing_crescent), do: ~t"Waxing crescent"
  defp phase_message(:first_quarter), do: ~t"First quarter"
  defp phase_message(:waxing_gibbous), do: ~t"Waxing gibbous"
  defp phase_message(:full_moon), do: ~t"Full moon"
  defp phase_message(:waning_gibbous), do: ~t"Waning gibbous"
  defp phase_message(:last_quarter), do: ~t"Last quarter"
  defp phase_message(:waning_crescent), do: ~t"Waning crescent"

  defp with_locale(locale, fun) do
    Gettext.with_locale(LocalizePad.Gettext, gettext_locale(locale), fun)
  end

  defp gettext_locale(locale) do
    case Localize.validate_locale(locale) do
      {:ok, language_tag} -> to_string(language_tag.language)
      {:error, _reason} -> "en"
    end
  end

  # CLDR's percent, so a German sheet writes `29 %` with its non-breaking
  # space and an English one writes `29%` without.
  defp lit_percentage(fraction, locale) do
    case Localize.Number.to_string(fraction,
           locale: locale,
           format: :percent,
           fractional_digits: 0
         ) do
      {:ok, formatted} -> formatted
      {:error, _reason} -> "#{round(fraction * 100)}%"
    end
  end

  @doc """
  The coordinates of a zone's principal city.

  ### Arguments

  * `zone` - an IANA zone identifier.

  ### Returns

  * `{:ok, {longitude, latitude}}`, in the order Astro takes them.

  * `:error` when the zone is not in IANA's table, which is the case for the
    backward-compatibility links it deliberately leaves out.

  ### Examples

      iex> {:ok, {longitude, latitude}} = LocalizePad.Almanac.coordinates("America/Chicago")
      iex> {Float.round(longitude, 2), Float.round(latitude, 2)}
      {-87.65, 41.85}

      iex> LocalizePad.Almanac.coordinates("Middle/Earth")
      :error

  """
  @spec coordinates(String.t()) :: {:ok, {float(), float()}} | :error
  def coordinates(zone) when is_binary(zone) do
    Map.fetch(@coordinates, zone)
  end

  @doc """
  Recognises a line asking for a sun or moon event.

  ### Arguments

  * `tokens` - the tokens for one line.

  * `options` - a keyword list of options.

  ### Options

  * `:zone` - the reader's own IANA zone, used when the line names no place.

  * `:locale` - the locale the answer is written in.

  ### Returns

  * `{:ok, {:almanac, event, slots}}` when the line names an event.

  * `:error` otherwise, which is the common case — the line is then parsed as
    an ordinary expression.

  ### Examples

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("sunrise tomorrow in Chicago", locale: :en)
      iex> {:ok, {:almanac, event, slots}} = LocalizePad.Almanac.match(tokens)
      iex> {event, slots.zone}
      {:sunrise, "America/Chicago"}

      iex> {:ok, tokens} = LocalizePad.Tokenizer.tokenize("19 + 22", locale: :en)
      iex> LocalizePad.Almanac.match(tokens)
      :error

  """
  @spec match([Token.t()], keyword()) :: {:ok, node_type()} | :error
  def match(tokens, options \\ []) when is_list(tokens) do
    words = Enum.map(tokens, &(&1.source |> String.trim() |> String.downcase()))

    case event(words, Keyword.get_lazy(options, :locale, &Localize.get_locale/0)) do
      {:ok, event} -> {:ok, {:almanac, event, slots(tokens, options)}}
      :error -> :error
    end
  end

  # `Sonnenaufgang`, `lever du soleil`, `月の出` — the vocabulary is the
  # reader's, and lives with the rest of it in `LocalizePad.Lexicon`.
  defp event(words, locale), do: Lexicon.almanac_event(words, locale)

  # The place named on the line wins over the reader's own, which is the whole
  # point of naming one.
  defp slots(tokens, options) do
    locale = Keyword.get_lazy(options, :locale, &Localize.get_locale/0)

    %{
      date: tokens |> Enum.find(&(&1.kind == :temporal)) |> value(),
      zone: place(tokens, locale) || home(Keyword.get(options, :zone)),
      locale: locale
    }
  end

  # The reader's zone tells the time everywhere on a sheet, but it only says
  # where they are if IANA gives it a city. `Etc/UTC` does not, and neither do
  # the older names browsers still report, `Asia/Calcutta` among them. Those
  # are no place at all here, so the line asks for one rather than complaining
  # about a name the reader never typed.
  defp home(zone) do
    if Map.has_key?(@coordinates, zone) do
      zone
    end
  end

  defp value(nil), do: nil
  defp value(%Token{value: value}), do: value

  # Three ways a line can say where, in the order they are trusted.
  #
  # A zone token is one the tokenizer already resolved — `Chicago` became
  # `America/Chicago` on the way in, by the same table that reads `6pm Sydney
  # in Chicago`.
  #
  # Otherwise a place is whatever follows `in`, looked up among every city
  # IANA names a zone for. That vocabulary is far wider than the one the rest
  # of the sheet uses, and deliberately so: `Yap` and `Thule` are words that
  # would be dangerous to treat as places in an ordinary note, and are plainly
  # places in a line that has already asked for a sunrise.
  #
  # And a place that cannot be found is `{:unknown, name}` rather than
  # nothing, because nothing would fall through to the reader's own city and
  # answer confidently for Sydney a question that named Longyearbyen.
  defp place(tokens, locale) do
    case Enum.find(tokens, &(&1.kind == :zone)) do
      %Token{value: %{name: name}} -> name
      %Token{value: name} when is_binary(name) -> name
      _no_zone_token -> named_place(tokens, locale)
    end
  end

  defp named_place(tokens, locale) do
    case tokens |> Enum.drop_while(&(not preposition?(&1, locale))) |> Enum.drop(1) do
      [] -> nil
      following -> lookup(following, locale)
    end
  end

  # The role, not the word, so `Sonnenaufgang in Tokio` and `lever du soleil à
  # Tokyo` reach this the same way — even though the events themselves are
  # only named in English so far.
  defp preposition?(%Token{kind: :keyword, source: source}, locale) do
    Lexicon.role(String.downcase(source), language(locale)) == {:ok, :to}
  end

  defp preposition?(_token, _locale), do: false

  # `Port Moresby`, `Ho Chi Minh City` and `New Salem, North Dakota` are each
  # one name in several words, so the longest run wins — exactly as the
  # tokenizer matches multi-word zone names.
  #
  # The run is bounded by the longest name in the table rather than by a count
  # of words. A count cannot bound it: `New Salem (Dakota du Nord)` is five
  # words and seven tokens, `Saint-Jean de Terre-Neuve` three words and more
  # tokens again, and how a name's commas, parentheses and hyphens are split
  # is the tokenizer's business. Counting words stopped at three, so neither
  # of those names could ever be matched.
  # Longest first, so the longest name that matches wins.
  defp runs(tokens) do
    limit = Cities.maximum_length()

    tokens
    |> Stream.scan({"", nil}, &appended/2)
    |> Stream.map(fn {text, _ending} -> text end)
    |> Enum.take_while(&(String.length(&1) <= limit))
    |> Enum.reverse()
  end

  # A token's text appended to the run before it, with a space wherever the
  # reader left one — which the tokenizer records as a gap between the end of
  # one token and the start of the next. Reassembling the line this way is
  # what lets a name hold the punctuation CLDR writes into it.
  defp appended(%Token{} = token, {text, ending}) do
    {text <> separator(ending, token) <> token.source, token.start + token.length}
  end

  defp separator(nil, _token) do
    ""
  end

  defp separator(ending, %Token{start: start}) when start > ending do
    " "
  end

  defp separator(_ending, _token) do
    ""
  end

  # Matched in lower case and reported as typed. The reader wrote `Atlantis`
  # and the message that comes back should say `Atlantis`.
  defp lookup(tokens, locale) do
    found = Enum.find_value(runs(tokens), &zone_for(&1, locale))

    found || {:unknown, words(tokens)}
  end

  # The reader's own language first, then English, because somebody pasting a
  # booking confirmation is not switching locale first. The exact spelling is
  # tried in both before either is tried with its accents folded away, so a
  # name that matched exactly can never be answered by a folded near-miss.
  defp zone_for(run, locale) do
    name = Name.normalize(run)
    folded = Name.fold(run)

    Map.get(cities(locale), name) || Map.get(cities(:en), name) ||
      Map.get(Cities.folded(locale), folded) || Map.get(Cities.folded(:en), folded)
  end

  # The name to report when nothing matched: the words the reader typed, and
  # not the punctuation or the date that may follow them.
  defp words(tokens) do
    {leading, rest} = Enum.split_while(tokens, &(&1.kind == :word))

    leading
    |> without_date_particle(rest)
    |> Enum.map_join(" ", &String.trim(&1.source))
  end

  # A word standing immediately before a date is introducing that date rather
  # than continuing the name. English stops on its own, because `on` carries a
  # role and arrives as a keyword; French `le`, German `am` and Spanish `el`
  # carry none and arrive as ordinary words, so the run read straight through
  # them and the message came back as `Nulleparte le`, `Nirgendwo am` and
  # `Ningunaparte el` — the reader's own word, with a particle stuck to it.
  #
  # Only the last word goes, and only when a name is left without it, so a
  # name of several words keeps every one: `Ho Chi Minh City` is followed by a
  # keyword rather than a date and never reaches here at all.
  defp without_date_particle([_first, _second | _more] = leading, [
         %Token{kind: :temporal} | _rest
       ]) do
    Enum.drop(leading, -1)
  end

  defp without_date_particle(leading, _rest) do
    leading
  end

  # Every city IANA names a zone for, in the reader's own language. The table
  # is built when `Almanac.Cities` compiles, where the zones it covers and the
  # names it derives are explained; it was read lazily into
  # `:persistent_term`, which collects the whole node on every write.
  defp cities(locale) do
    Cities.get(locale)
  end

  # The lexicon is keyed by language, so a regional tag reads its parent's
  # vocabulary rather than falling all the way back to English.
  defp language(locale) do
    case Localize.validate_locale(locale) do
      {:ok, tag} -> String.to_existing_atom(to_string(tag.language))
      {:error, _reason} -> :en
    end
  rescue
    ArgumentError -> :en
  end

  @doc """
  The zones this module can place.

  ### Returns

  * A list of IANA identifiers.

  ### Examples

      iex> "Europe/Paris" in LocalizePad.Almanac.zones()
      true

  """
  @spec zones() :: [String.t()]
  def zones, do: Map.keys(@coordinates)
end
