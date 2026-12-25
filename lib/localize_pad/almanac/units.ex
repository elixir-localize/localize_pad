defmodule LocalizePad.Almanac.Units do
  @moduledoc """
  The names people write for a unit of measure, and the CLDR unit each means.

  `Localize.Unit` identifiers are English: `week`, `kilometer`,
  `mile-per-hour`. CLDR knows what each is called in every locale, and turning
  that around is what makes `Wochen`, `semaines` and `週間` all `week`.

  The names are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for.

  ## Where the names come from

  They are CLDR's, read through Localize, or made from CLDR's by the rules
  below. One is given by hand, the Australian `cup`.

  ## Both grammatical numbers

  CLDR's display name is the plural, `Wochen`, but people write `1 Woche` as
  readily as `3 Wochen`. The singular comes from formatting a quantity of one
  and dropping the number, which is the only way to be right in a language with
  more than two plural categories.

  ## Prefixed units

  CLDR names prefixed units too — `kilometer` is `kilomètres` in French and
  `キロメートル` in Japanese — but they are not in its list of units, so they have
  to be asked for by name. Twenty prefixes against every unit would mostly be
  names nobody writes, so only the prefixes people use are asked for, against
  the units people prefix.

  ## Two spellings of English

  CLDR spells a unit one way per locale, so `en` has only `square meters` and
  `en-GB` only `square metres`. A reader of either may write both, so every
  English locale reads its own names first and then the others'.

  ## Whose gallon

  The order matters, because `gallons` is the imperial one in `en-GB` and the
  American in `en`. Outside America the British names come before the American,
  so a pint is imperial in Australia too, where CLDR says only `pints
  Imperial`. `local/2` asks the same of a unit found some other way.

  ## Forms CLDR does not write

  German's cases, Japanese's other spellings of `か月` and `imperial gallons`
  for `Imp. gallons` are derived here from the names CLDR has, and a derived
  form never displaces a name that CLDR wrote. A `cup` in Australia is the
  metric one, which CLDR does not say.

  """

  @behaviour LocalizePad.Almanac.Names
  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Locales, Names, Table}
  alias LocalizePad.Name

  # Characters that carry a whole word on their own, so that a name written
  # with any of them is a word however short it looks. See `indexable?/1`.
  @ideographic ~r/[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/u

  # The counter `ka`, as Japanese writes it in front of 月 for a month. See
  # `inflections/2`.
  @month_counters ~w(ヶ ヵ カ ケ 箇)

  # What a longer name opens with: its first word, or its first character in a
  # script that does not put spaces between them. See `opens?/2`.
  @opening ~r/^(?:[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]|[\p{L}\p{M}]+)/u

  # The two spellings of English, the American last. See the moduledoc.
  @english [:"en-GB", :en]

  # 250 ml by Australian standard, where the British cup is 284 and the
  # American 237. CLDR has all three and calls none of them plain `cup` there.
  @given %{"en-AU": %{"cup" => "cup-metric", "cups" => "cup-metric"}}

  # A name German attaches its long genitive `-es` to. See `inflections/2`.
  @consonant_final ~r/[^aeiouäöüy]$/u

  # The prefixes people write, against the units people prefix.
  @prefixes ~w(kilo milli centi micro nano mega giga tera deci hecto)

  @prefixable ~w(
    meter gram liter second byte bit watt joule hertz ampere volt ohm
    pascal newton tonne calorie mole
  )

  @doc """
  Resolves the name of a unit to its CLDR identifier.

  ### Arguments

  * `name` is the name of a unit, in any case, with or without its accents.

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * `{:ok, identifier}` where `identifier` is a CLDR unit name, or

  * `:error` when the name is not a unit in that language.

  ### Examples

      iex> LocalizePad.Almanac.Units.resolve("Wochen", :de)
      {:ok, "week"}

      iex> LocalizePad.Almanac.Units.resolve("Woche", :de)
      {:ok, "week"}

      iex> LocalizePad.Almanac.Units.resolve("kilometres", :fr)
      {:ok, "kilometer"}

      iex> LocalizePad.Almanac.Units.resolve("Frühstück", :de)
      :error

  """
  @impl Names
  @spec resolve(String.t(), Locales.locale()) :: {:ok, String.t()} | :error
  def resolve(name, locale \\ :en) do
    Names.resolve(__MODULE__, name, locale)
  end

  @doc """
  The unit a reader's country means by the name of another.

  Britain and America both have a gallon and do not agree what is in it. A
  table of aliases such as Unity's has one of the two, so this says which the
  reader meant.

  ### Arguments

  * `identifier` is a CLDR unit name, such as `gallon`.

  * `locale` is the reader's locale. The default is `:en`.

  ### Returns

  * A CLDR unit name, which is `identifier` itself for every unit but those few.

  ### Examples

      iex> LocalizePad.Almanac.Units.local("gallon", :"en-GB")
      "gallon-imperial"

      iex> LocalizePad.Almanac.Units.local("gallon", :en)
      "gallon"

      iex> LocalizePad.Almanac.Units.local("meter", :"en-GB")
      "meter"

  """
  @spec local(String.t(), Locales.locale()) :: String.t()
  def local(identifier, locale \\ :en)

  def local(identifier, locale) when is_binary(identifier) do
    name = String.replace(identifier, "-", " ")

    case resolve(name, locale) do
      {:ok, local} -> variety(identifier, local)
      :error -> identifier
    end
  end

  def local(not_an_identifier, _locale) do
    not_an_identifier
  end

  # `gallon-imperial` is a kind of `gallon`. Anything else that shares its name
  # is another unit, and not what was asked.
  defp variety(identifier, local) do
    if String.starts_with?(local, identifier <> "-") do
      local
    else
      identifier
    end
  end

  @doc """
  Whether a word can open a name that goes on past it.

  Few words can, so asking this first spares the search for a longer name at
  every word of a line. `square` opens `square meters`, and `breakfast`
  nothing.

  ### Arguments

  * `word` is the word as written, in any case, with or without its accents.

  * `locale` is the locale it is written in. The default is `:en`.

  ### Returns

  * `true` or `false`.

  ### Examples

      iex> LocalizePad.Almanac.Units.opens?("square")
      true

      iex> LocalizePad.Almanac.Units.opens?("breakfast")
      false

  """
  @spec opens?(String.t(), Locales.locale()) :: boolean()
  def opens?(word, locale \\ :en)

  def opens?(word, locale) when is_binary(word) do
    opening = word |> Name.fold() |> opening()

    match?({:ok, true}, Table.fetch(__MODULE__, locale, {:opening, opening}))
  end

  def opens?(_not_a_word, _locale) do
    false
  end

  @doc """
  The length of the longest name a locale can match, in characters.

  ### Arguments

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * An integer.

  ### Example

      iex> LocalizePad.Almanac.Units.maximum_length(:en) >= String.length("square kilometers")
      true

  """
  @impl Names
  @spec maximum_length(Locales.locale()) :: non_neg_integer()
  def maximum_length(locale \\ :en) do
    Names.maximum_length(__MODULE__, locale)
  end

  @doc false
  @impl Table
  def rows(locale_id) do
    given = Map.get(@given, locale_id, %{})

    named =
      locale_id
      |> read_in()
      |> Enum.map(&units/1)

    layers = [given | named]

    openings(layers) ++ Names.rows(layers)
  end

  defp openings(layers) do
    for layer <- layers,
        name <- Map.keys(layer),
        folded = Name.fold(name),
        opening = opening(folded),
        opening not in ["", folded],
        uniq: true do
      {{:opening, opening}, true}
    end
  end

  # Text that starts with neither a letter nor a character opens nothing.
  defp opening(folded) do
    case String.valid?(folded) and Regex.run(@opening, folded) do
      [opening] -> opening
      _none -> ""
    end
  end

  defp read_in(:en) do
    Enum.reverse(@english)
  end

  defp read_in(locale_id) do
    if language(locale_id) == :en do
      Enum.uniq([locale_id | @english])
    else
      [locale_id]
    end
  end

  # Names collide: `week` and `week-person` are both `Wochen` in German. The
  # simpler identifier is what someone writing `Wochen` means, so units are
  # taken simplest first and none overwrites another.
  defp units(locale_id) do
    language = language(locale_id)

    identifiers()
    |> Enum.sort_by(&{length(String.split(&1, "-")), String.length(&1)})
    |> Enum.flat_map(&names_for(&1, locale_id, language))
    |> Enum.reduce(%{}, fn {name, identifier}, names ->
      Map.put_new(names, name, identifier)
    end)
  end

  defp identifiers do
    prefixed = for prefix <- @prefixes, unit <- @prefixable, do: prefix <> unit

    listed =
      Localize.Unit.known_units_by_category()
      |> Map.values()
      |> List.flatten()

    listed ++ prefixed
  end

  # A unit contributes its plural display name and its singular form.
  defp names_for(unit, locale_id, language) do
    [display_name(unit, locale_id), singular(unit, locale_id)]
    |> Enum.reject(&is_nil/1)
    |> Enum.flat_map(&[&1 | inflections(&1, language)])
    |> Enum.filter(&indexable?/1)
    |> Enum.map(&{Name.normalize(&1), unit})
    |> Enum.uniq()
  end

  # Whether a name is worth indexing at all.
  #
  # A name of one or two letters is an abbreviation rather than a word —
  # German's `em`, and `°R` for degree Rankine in several locales — and those
  # collide with ordinary words far more often than they help, while Unity's
  # alias table already covers the ones worth having.
  #
  # That premise is about alphabetic scripts, where two letters is no word. It
  # is false wherever one character is one, and a plain length test was
  # therefore a Latin rule applied to every script: every Japanese unit of time
  # is written in one or two characters — 日, 年, 分, 秒, 時間, 週間, か月 — so
  # 44 of Japanese's 230 names were dropped, its whole time vocabulary among
  # them, and `3日前` had no unit to be three of.
  #
  # Measuring the script instead costs nothing anywhere else. English has no
  # display name this short, Chinese and Korean have none either, and `em` and
  # `°R` are still dropped — they are letters, whatever locale names them.
  defp indexable?(name) do
    String.length(name) >= 3 or Regex.match?(@ideographic, name)
  end

  # German's dative plural takes an `-n`, and prepositions govern it: `nach 3
  # Jahren`, `in 3 Monaten`, `vor 3 Tagen`. CLDR holds `Jahr` and `Jahre` and
  # has no reason to hold `Jahren`, so the form a German writes after a
  # preposition was not a unit at all — while `3 Wochen` worked, its plural
  # already ending in `-n`, which is what made the gap look arbitrary.
  #
  # This is the German sibling of the trailing-`s` heuristic in
  # `LocalizePad.Temporal.Recurrence`, and it is bounded the same way: it adds
  # one form per name inside a table already known to be units, rather than
  # retrying unresolved words against thousands of aliases. A form it invents
  # that is not a word — `Fußn` — is never typed and never looked up, and
  # `Map.put_new/3` means an invented form can never displace a real name.
  #
  # The genitive singular takes `-s` or `-es`, and a reader naming a day inside
  # a period reaches for it: `letzter Tag des Monats`, `des Jahres`, `des
  # Quartals`. Both endings are written, so both are added; `-es` goes only on
  # a stem ending in a consonant, which is the rule German follows and which
  # keeps the plural `Monate` from also becoming `Monatees`.
  defp inflections(name, :de) do
    dative(name) ++ genitive(name)
  end

  # Japanese writes the counter `ka` five ways and CLDR records one of them.
  # `か月` is the display name for a month; `ヶ月` is what a reader reaches for,
  # with `ヵ月`, `カ月` and `ケ月` all in use and `箇月` the character the small kana
  # abbreviate. The glyph differs, the word does not, so `2ヶ月前` was not a
  # duration while `2か月前` was.
  #
  # Bounded exactly as the German clause above: `か月` is the only Japanese unit
  # name that contains `か` at all, so this adds five spellings of one word to
  # a table already known to be units, and `Map.put_new/3` means none of them
  # can displace a name CLDR wrote.
  defp inflections(name, :ja) do
    if String.contains?(name, "か月") do
      Enum.map(@month_counters, &String.replace(name, "か月", &1 <> "月"))
    else
      []
    end
  end

  # CLDR writes `Imp. gallons` and `pints Imperial`, and people write `imperial
  # gallons`, `imp gallons` and `imperial pints`.
  defp inflections(name, :en) do
    cond do
      String.contains?(name, "Imp. ") ->
        [String.replace(name, "Imp. ", "imperial "), String.replace(name, "Imp. ", "imp ")]

      String.ends_with?(name, " Imperial") ->
        base = String.replace_suffix(name, " Imperial", "")
        ["imperial " <> base, "imp " <> base]

      true ->
        []
    end
  end

  defp inflections(_name, _language) do
    []
  end

  defp dative(name) do
    if String.ends_with?(name, "n") do
      []
    else
      [name <> "n"]
    end
  end

  defp genitive(name) do
    if String.ends_with?(name, "s") do
      []
    else
      [name <> "s" | long_genitive(name)]
    end
  end

  defp long_genitive(name) do
    if Regex.match?(@consonant_final, name) do
      [name <> "es"]
    else
      []
    end
  end

  # The language alone, since `de-AT` inflects exactly as `de` does.
  defp language(locale_id) do
    case Localize.validate_locale(locale_id) do
      {:ok, language_tag} -> language_tag.language
      {:error, _reason} -> :und
    end
  end

  defp display_name(unit, locale) do
    case Localize.Unit.display_name(unit, locale: locale) do
      {:ok, name} -> name
      _other -> nil
    end
  end

  defp singular(unit, locale) do
    case singular_name(unit, locale) do
      {:ok, name} -> name
      _other -> nil
    end
  end

  defp singular_name(unit, locale) do
    with {:ok, quantity} <- Localize.Unit.new(1, unit),
         {:ok, formatted} <- Localize.Unit.to_string(quantity, locale: locale),
         {:ok, one} <- Localize.Number.to_string(1, locale: locale) do
      without_number(formatted, one)
    end
  end

  # Some names are written around their number — Japanese's `時速 1 キロメートル`,
  # and `Beaufort 1` — and what is left of those is not a name.
  defp without_number(formatted, one) do
    cond do
      String.starts_with?(formatted, one) ->
        {:ok, formatted |> String.replace_prefix(one, "") |> String.trim()}

      one in String.split(formatted) ->
        :error

      true ->
        {:ok, formatted}
    end
  end
end
