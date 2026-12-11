# Matching a name somebody typed to the thing CLDR names

**Status:** draft, 2026-12-11

Every one of these libraries has to turn a name a person wrote into an identifier: a unit, a currency, a time zone, a city, a territory, a calendar, a month, a weekday. Each has built its own matcher, each matcher is good at something the others are not, and none of them is shared. This is a proposal to build the matching once, in Localize, and a measurement of what that would remove from Unity and from LocalizePad.

## What exists today

Three implementations, with evidence rather than impressions.

* **Unity** — `Unity.Aliases` (424 lines) holds 144 hand-written abbreviations, plus an English plural derived at compile time for every CLDR unit, plus `Unity.Aliases.Plural` (262 lines) of run-time respelling candidates for SI prefixes and British spellings. There is no `locale` parameter anywhere in either module, so a German or Japanese unit name cannot resolve at all. **89 of the 144 hand-written abbreviations are character-for-character CLDR's own English short or narrow display name** for the unit they map to, which means CLDR already knows them and Unity is maintaining a copy.

* **LocalizePad** — nine compile-time tables, each a reverse index from a CLDR name to an identifier, in every locale the app supports. `LocalizePad.Name` normalizes and folds, `LocalizePad.Almanac` matches a name that spans several tokens, and the whole thing was built over the last three commits. It is locale-aware, which Unity is not; it has no morphology at all, which Unity does.

* **Localize** — holds the data both of the others reverse-index, and exposes no reverse direction. `Localize.Unit` offers `known_categories/0`, `known_units_by_category/0` and `known_usages/0`; nothing maps a name back to a unit. `Localize.Unit.display_name/2` gives the name for an identifier, per locale and per style, and is what both reverse indexes are built from.

So the data is in one place, the forward direction is in one place, and the reverse direction has been written twice with disjoint capabilities.

## What the matching actually consists of

Pulled out of what LocalizePad now does and what Unity does, a matcher for a CLDR name space is the same seven things every time.

* **A reverse index per locale**, built at compile time from the forward names, keyed by a normalized form. Not lazily at run time: a lazy cache keyed by the locale CLDR *matched* while holding a value built from the locale *given* poisons itself, which is the defect that started this work.

* **Normalization** — case folding, trimming, and dropping the format characters CLDR writes into names. The German exemplar city for `Atlantic/Reykjavik` is `Reykja<U+00AD>vík`, with a soft hyphen nobody types.

* **Accent folding, as a second pass only** — tried after every exact spelling in every locale has missed, so a name that matches exactly is never answered by somebody else's near-miss. Folding has to be restricted by script: kana writes a voiced consonant as a base plus a combining mark, so `ダ` is `タ` followed by U+3099 and folding marks everywhere turns Amsterdam into a word that is not Amsterdam.

* **A locale fallback chain** — the reader's own names first, then English, because half the world's software prints the IANA zone name and the ISO currency code and a pasted booking confirmation does not switch locale first.

* **Multi-word names** — `New Salem, Dakota del Norte` is one name. It cannot be bounded by a word count: the longest names run to five words and carry commas, parentheses, hyphens and apostrophes. LocalizePad bounds the run by the longest name in the table in characters.

* **Morphology, per language** — Unity's English plurals and respellings. This is the part that must stay pluggable rather than shared, because it is language-specific and because the rules differ by name space: a unit pluralizes, a city does not.

* **A closed rule** — a candidate spelling is accepted only if it is itself a known name, so an ordinary word is never promoted. Unity states this explicitly and it is the right rule for all of them.

## The shape of the shared facility

A name space is declared once, and the index, the normalization, the folding and the fallback come with it.

```elixir
defmodule MyApp.Units do
  use Localize.Name.Index,
    locales: Localize.supported_locales(),
    names: {Localize.Unit, :display_name, styles: [:long, :short, :narrow]},
    identifiers: {Localize.Unit, :known_units},
    fold: :latin,
    morphology: MyApp.Units.English
end

iex> MyApp.Units.resolve("Fuß", :de)
{:ok, "foot"}
iex> MyApp.Units.resolve("millilitres", :en)
{:ok, "milliliter"}
iex> MyApp.Units.maximum_length()
27
```

`use` builds the tables at compile time into module constants, so there is no process, no cache and no run-time write. The three pieces a caller supplies are the name source, the identifier list and the optional morphology; everything else is the same for units, currencies, zones, territories, calendars and month and weekday names.

Two things the facility must get right that are easy to miss.

* **A Unicode pattern raises on invalid UTF-8** rather than failing, so every normalizer needs to step around text that is not text. `String.replace(name, ~r/\p{Cf}/u, "")` raises `ArgumentError` on a line pasted from another encoding, and these functions sit on a render path.

* **The locale a table is keyed by is the locale CLDR matched**, not the one the caller named. `Localize.Locale.cldr_locale_id_from/1` is a matcher, so `:ru`, `:it` and `:"zh-Hant"` all answer `:en`, and the codomain includes `:und`, which `Localize.supported_locales/0` appends and the configured list does not.

## What this removes from Unity

* **Roughly 89 of the 144 hand-written abbreviations go away**, replaced by CLDR's own short and narrow display names, which the facility indexes without being told about them.

* **The 55 that remain are genuinely hand-written** and stay: ASCII fallbacks for names CLDR spells with a non-ASCII character (`um` for `µm`, `ug` for `µg`), informal plurals (`lbs`), and symbols CLDR does not carry (`pc` for parsec).

* **Unity becomes locale-aware, which today it cannot be.** `3 Meter in Fuß` resolves in LocalizePad and not in Unity, for no reason other than that Unity's resolver has no locale to resolve in. CLDR has the names: `hour` is `Std.` in German, `h` in French and `時間` in Japanese.

* **The compile-time plural derivation and the alias table merge into one declaration.** `Unity.Aliases.Plural` keeps its rules, which are real English morphology and belong to Unity, but it stops owning the table and becomes the `morphology:` hook.

* **Unity gains accent folding and format-character handling** that it does not have today, at no cost.

## What this removes from LocalizePad

* **Nine near-identical compile-time table modules collapse** into nine declarations. `Almanac.Cities`, `Units.Index`, `Currency.Names`, `Zones.Tables`, `Scanner.CalendarNames`, `Recurrence.Names` and `Lexicon.Tables` are the same twenty lines each with a different name source.

* **`LocalizePad.Name` moves upstream** more or less unchanged, with its normalize, fold and folded-index.

* **The multi-word run logic moves with it**, including the longest-name bound, which is the only part the app had to invent.

* **What stays in the app** is the part that is genuinely the app's: which name spaces a line may mention, and in what order the tokenizer offers a word run to each of them.

## What stays out

* **Fuzzy matching, edit distance and did-you-mean.** The rule is exact, then folded, then nothing. A suggestion facility is a separate thing and should not be able to answer a lookup.

* **Transliteration.** `Reikiavik` is CLDR's Spanish name for Reykjavik and resolves because Spanish says so, not because anything transliterated it.

* **Anything that promotes an arbitrary word to a name.** No trailing-s stripping, no prefix matching.

## Open questions

* **Where does it live** — a new `Localize.Name`, or inside each of `Localize.Unit`, `Localize.Currency` and the rest? One module that any name space declares against is less code; per-module resolvers are more discoverable from the thing being resolved.

* **How much does baking every locale cost a consumer.** LocalizePad's nine tables are about 1 MiB of module constants for eight locales. A consumer supporting forty locales would pay five times that, so the locale list has to be the consumer's choice and the default has to be the configured locales rather than all of CLDR.

* **Does folding ever collide** in a name space the app has not measured. Zero collisions in LocalizePad's four name-keyed tables across all eight locales, but the facility should check at compile time and say so rather than silently keeping whichever key sorted first.

* **Whether the morphology hook is per language or per name space**, since Unity needs English unit plurals and a currency name space would need none.

## Tasks

* [ ] Decide where the facility lives and settle the declaration shape.

* [ ] Build `Localize.Name` — normalize, fold, folded index, with the invalid-UTF-8 and script-restriction traps covered by tests.

* [ ] Build the index builder, keyed by the matched locale, with a compile-time collision report.

* [ ] Port one LocalizePad name space to it as a proof, and compare the built table byte-for-byte against the existing one.

* [ ] Port the remaining eight.

* [ ] Port Unity's alias table, keeping the 55 hand-written entries and the English morphology as a hook, and verify every name that resolves today still resolves.
