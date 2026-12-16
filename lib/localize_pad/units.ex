defmodule LocalizePad.Units do
  @moduledoc """
  Resolving unit names written in the reader's own language.

  ## The gap this fills

  `Localize.Unit` identifiers are English: `week`, `kilometer`, `mile-per-hour`.
  `Localize.Unit.new(1, "Woche")` fails, and so a German sheet could write
  `1.234,5` correctly and then be unable to say what it was 1234.5 *of*.

  But CLDR knows what a week is called in every locale — that is what
  `display_name/2` is for. Turning that around gives a name-to-identifier index
  per locale, built from data already present, with no vocabulary authored here.
  `3 Wochen` resolves for the same reason `10. Juni` parses: someone at Unicode
  wrote it down and Localize ships it.

  ## Both grammatical numbers

  `display_name/2` returns the plural — "Wochen" — but people write `1 Woche`
  as readily as `3 Wochen`. The singular comes from formatting a quantity of
  *one* and dropping the number, which is the only way to be right in a
  language with more than two plural categories.

  ## English still resolves everywhere

  The index is consulted *after* Unity's alias table, so `km`, `kg` and `mph`
  keep working on a German sheet — SI abbreviations are international, and a
  reader who types them means them.

  ## Prefixed units

  `display_name/2` answers for prefixed identifiers too — `kilometer` is
  "kilomètres" in French and "キロメートル" in Japanese — but the prefixed forms
  are not in CLDR's unit list, so they have to be asked for by name.

  Asking for all of them would mean twenty prefixes against a hundred and
  fifty-five units, most of which nobody writes. The index generates the
  prefixes people use against the units people prefix, which is a couple of
  hundred entries per locale.

  German hid this: "Kilometer" is the identifier `kilometer` but for its
  capital, so it resolved through Unity's table by accident. French and Spanish
  do not have that luck, and `1234,5 mètres en kilomètres` failed until the
  prefixed forms were indexed.

  """

  alias LocalizePad.Units.Index

  # Real units whose names are also ordinary English words. `cup` is a cooking
  # measure and a thing you drink from; `stone` weighs fourteen pounds and sits
  # in a garden; `point` is 1/72 inch and is also what somebody scores.
  #
  # Unity is right to have every one of them — `2 cups to mL` and `11 stone to
  # kg` are real conversions, and narrowing its vocabulary would break those
  # for every consumer. The problem is only ever in prose: `hotel * 3 nights`
  # answered `360 nights`, and `500 + 300 points` refused outright, because a
  # notepad line mixes arithmetic with words and these words lost the toss.
  #
  # So the reading is decided per line rather than per word — see
  # `LocalizePad.Tokenizer`. This list is what that decision applies to.
  #
  # English only. The ambiguity is a property of the language, not of the unit:
  # a German writes `Nächte`, which is nothing like `Nacht` the unit, and the
  # CLDR display-name index is not consulted for English at all.
  @everyday ~w(
    bar bars
    bit bits
    cup cups
    drop drops
    item items
    knot knots
    night nights
    part parts
    point points
    stone stones
  )

  # Characters that carry a whole word on their own, so that a name written
  # with any of them is a word however short it looks. See `indexable?/1`.
  @ideographic ~r/[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/u

  # The counter `ka`, as Japanese writes it in front of 月 for a month. See
  # `inflections/2`.
  @month_counters ~w(ヶ ヵ カ ケ 箇)
  # The prefixes people write, against the units people prefix.
  @prefixes ~w(kilo milli centi micro nano mega giga tera deci hecto)

  # A name German attaches its long genitive `-es` to. See `inflections/2`.
  @consonant_final ~r/[^aeiouäöüy]$/u

  @prefixable ~w(
    meter gram liter second byte bit watt joule hertz ampere volt ohm
    pascal newton tonne calorie mole
  )

  @doc """
  Whether a unit name is also an ordinary English word.

  ### Arguments

  * `name` - the word to test.

  ### Returns

  * `true` or `false`.

  ### Examples

      iex> LocalizePad.Units.everyday?("nights")
      true

      iex> LocalizePad.Units.everyday?("kilometer")
      false

  """
  @spec everyday?(String.t()) :: boolean()
  def everyday?(name) when is_binary(name) do
    String.downcase(name) in @everyday
  end

  @doc """
  Resolves a unit name written in the given locale.

  ### Arguments

  * `name` - the unit name as written.

  * `locale` - the locale whose unit vocabulary applies.

  ### Returns

  * `{:ok, identifier}` where identifier is the CLDR unit name.

  * `:error` when the name is not a unit in that locale.

  ### Examples

      iex> LocalizePad.Units.resolve("Wochen", :de)
      {:ok, "week"}

      iex> LocalizePad.Units.resolve("Woche", :de)
      {:ok, "week"}

      iex> LocalizePad.Units.resolve("semaine", :fr)
      {:ok, "week"}

      iex> LocalizePad.Units.resolve("Frühstück", :de)
      :error

  """
  @spec resolve(String.t(), LocalizePad.Locales.locale()) :: {:ok, String.t()} | :error
  def resolve(name, locale) when is_binary(name) do
    locale
    |> index()
    |> Map.fetch(normalize(name))
  end

  @doc """
  Returns the whole name-to-identifier index for a locale.

  ### Arguments

  * `locale` - the locale to build for.

  ### Returns

  * A map of lowercased display name to CLDR unit identifier.

  ### Examples

      iex> LocalizePad.Units.index(:de) |> Map.get("wochen")
      "week"

  """
  @spec index(LocalizePad.Locales.locale()) :: %{String.t() => String.t()}
  def index(locale) do
    # Built for every locale a reader can ask in when `Units.Index` compiles;
    # it was built lazily into `:persistent_term`, which collects the whole
    # node on every write. Anything that is not a locale at all reads an empty
    # index, which is what building it produced.
    Index.get(locale)
  end

  @doc false
  @spec build(LocalizePad.Locales.locale()) :: %{String.t() => String.t()}
  def build(locale) do
    prefixed = for prefix <- @prefixes, unit <- @prefixable, do: prefix <> unit

    # Once, rather than per name: the locale reaching here is a language tag,
    # and resolving it thousands of times to ask the same question would be
    # thousands of answers to it.
    language = language(locale)

    Localize.Unit.known_units_by_category()
    |> Map.values()
    |> List.flatten()
    |> Kernel.++(prefixed)
    # Names collide: `week` and `week-person` are both "Wochen" in German. The
    # simpler identifier is what someone writing "Wochen" means, so process
    # units simplest-first and never overwrite.
    |> Enum.sort_by(&{String.split(&1, "-") |> length(), String.length(&1)})
    |> Enum.reduce(%{}, fn unit, index ->
      unit
      |> names_for(locale, language)
      |> Enum.reduce(index, fn {name, identifier}, acc ->
        Map.put_new(acc, name, identifier)
      end)
    end)
  end

  # A unit contributes its plural display name and its singular form.
  defp names_for(unit, locale, language) do
    [display_name(unit, locale), singular(unit, locale)]
    |> Enum.reject(&is_nil/1)
    |> Enum.flat_map(&[&1 | inflections(&1, language)])
    |> Enum.filter(&indexable?/1)
    |> Enum.map(&{normalize(&1), unit})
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
  defp inflections(name, "de") do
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
  defp inflections(name, "ja") do
    if String.contains?(name, "か月") do
      Enum.map(@month_counters, &String.replace(name, "か月", &1 <> "月"))
    else
      []
    end
  end

  defp inflections(_name, _language), do: []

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

  # The language alone. A tag reaches here — `de-AT` inflects exactly as `de`
  # does, and an earlier version of this matched the atom `:de` and so did
  # nothing at all for either, since a sheet always passes a tag.
  defp language(locale) do
    case Localize.validate_locale(locale) do
      {:ok, language_tag} -> to_string(language_tag.language)
      {:error, _reason} -> "und"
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
      {:ok, formatted |> String.replace_prefix(one, "") |> String.trim()}
    end
  end

  defp normalize(name), do: name |> String.trim() |> String.downcase()
end
