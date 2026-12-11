# Matching what somebody typed to the thing CLDR names

**Status:** draft, 2026-12-11

Every app that takes a name from a person has to turn it into an identifier — a unit, a currency, a country, a time zone, a city, a calendar, a month, a weekday. LocalizePad has now built that matching nine times over, and the ninth was the same twenty lines as the first. The matching is not specific to this app, CLDR supplies the data for most of what people name, and nothing in the Elixir ecosystem offers the reverse direction. This is a proposal to build it once and contribute it.

## Why it is worth contributing rather than keeping

* **Localize holds the data and exposes only the forward direction.** `Localize.Unit.display_name/2` gives the name for an identifier, per locale and per style. `Localize.Unit` offers `known_categories/0`, `known_units_by_category/0` and `known_usages/0`; nothing maps a name back to a unit. The same is true of territories, currencies and zones.

* **So every consumer builds the reverse index itself**, and gets a different subset of it right. LocalizePad's nine tables are locale-aware, strip CLDR's format characters, fold accents as a second pass and match names that span several words. An app that writes its own will get some of that and not the rest, and will not know which.

* **The hard parts are not obvious until they bite.** The traps below cost this session several hours each, and none of them is discoverable from the API docs.

* **Unity stays as it is.** Decided 2026-12-11: Unity is an English utility and a proof of concept, so its hand-written abbreviation table and its English morphology are the right shape for it and do not want localizing. It is evidence that the matching gets rebuilt, not a consumer to convert.

## What CLDR actually gives you to match against

Measured on CLDR 49 through Localize 1.14, which is what decides whether a name space is worth offering.

| Name space | Identifiers | Names in `en` | Good enough? |
|---|---|---|---|
| Territories | 295 | 295 | Yes |
| Time zones | 451 IANA | 447 exemplar cities | Yes |
| Currencies | 306 codes | 596 incl. plural forms | Yes |
| Units | — | 568 | Yes |
| Languages and scripts | 666 | 666 | Yes |
| Calendars | 19 | 19 | Yes |
| Months and weekdays | per calendar | per calendar and width | Yes |
| Points of interest | none | none | **No — CLDR has none** |

Territory and zone coverage is the strong case: 295 countries and 447 of 451 zones carry a localized name in every locale CLDR ships, and the counts hold up in `de` and `ja` (295 territories, 304 currencies, 642 and 645 language names).

Points of interest are the weak case and should be said out loud rather than discovered. CLDR's only places are time-zone exemplar cities — 447 of them worldwide, chosen to name a zone rather than to be a gazetteer. LocalizePad's almanac matches places against exactly those, which is why `sunrise in York` answers nothing while `sunrise in New York` works. A facility built on CLDR should offer places as *zone cities*, name that limit, and leave a real gazetteer to a consumer that brings its own data.

## What the matching consists of

The same seven things every time, pulled out of what LocalizePad now does.

* **A reverse index per locale**, built at compile time from the forward names. Not lazily at run time: a lazy cache keyed by the locale CLDR *matched* while holding a value built from the locale *given* poisons itself, which is the defect that started this work.

* **Normalization** — case folding, trimming, and dropping the format characters CLDR writes into names. The German exemplar city for `Atlantic/Reykjavik` is `Reykja<U+00AD>vík`, with a soft hyphen nobody types.

* **Accent folding as a second pass only**, after every exact spelling in every locale has missed, so a name that matches exactly is never answered by somebody else's near-miss. Spanish has 87 accented city keys; the Spanish name for Reykjavik is `Reikiavik` and the French is `Reykjavik`.

* **A locale fallback chain** — the reader's own names first, then English, because half the world's software prints the IANA zone name and the ISO currency code, and a pasted booking confirmation does not switch locale first.

* **Multi-word names** — `New Salem, Dakota del Norte` is one name. It cannot be bounded by a word count: the longest names run to five words and carry commas, parentheses, hyphens and apostrophes. Bound the run by the longest name in the table, in characters.

* **Morphology, per language and per name space** — a unit pluralizes, a city does not. This stays a hook the consumer supplies rather than something the facility knows.

* **A closed rule** — a candidate spelling is accepted only if it is itself a known name, so an ordinary word is never promoted to an identifier. No trailing-s stripping, no prefix matching.

## The shape of it

A name space is declared once, and the index, the normalization, the folding and the fallback come with it.

```elixir
defmodule MyApp.Places do
  use Localize.Name.Index,
    locales: Localize.supported_locales(),
    names: {Localize.DateTime.Timezone, :exemplar_city},
    identifiers: {Localize.DateTime.Timezone, :known_timezones},
    fold: :latin
end

iex> MyApp.Places.resolve("Reikiavik", :es)
{:ok, "Atlantic/Reykjavik"}
iex> MyApp.Places.resolve("Reykjavík", :de)
{:ok, "Atlantic/Reykjavik"}
iex> MyApp.Places.maximum_length()
27
```

`use` builds the tables at compile time into module constants, so there is no process, no cache and no run-time write. The three things a consumer supplies are the name source, the identifier list and the optional morphology; everything else is the same for every name space in the table above.

## Three traps the facility has to absorb

These are the ones that cost real time, and the reason a shared facility beats nine copies.

* **A Unicode pattern raises on invalid UTF-8** rather than failing. `String.replace(name, ~r/\p{Cf}/u, "")` raises `ArgumentError` on text pasted from another encoding, and so does `:unicode.characters_to_nfd_binary/1` by answering an error tuple that `String.graphemes/1` then chokes on. Matching sits on a render path, so every entry point needs the text scrubbed first.

* **Folding marks everywhere corrupts kana.** Japanese writes a voiced consonant as a base plus a combining mark — `ダ` is `タ` followed by U+3099 — so an unrestricted fold turns `アムステルダム` into a word that is not Amsterdam. Fold only where the mark sits on a Latin letter.

* **The locale a table is keyed by is the locale CLDR matched**, not the one the caller named. `Localize.Locale.cldr_locale_id_from/1` is a matcher, so `:ru`, `:it` and `:"zh-Hant"` all answer `:en`, and its codomain includes `:und`, which `Localize.supported_locales/0` appends and a configured locale list does not.

## What stays out

* **Fuzzy matching, edit distance and did-you-mean.** The rule is exact, then folded, then nothing. A suggestion facility is a separate thing and must not be able to answer a lookup.

* **Transliteration.** `Reikiavik` resolves because Spanish CLDR says so, not because anything transliterated it.

* **A gazetteer.** See the data table: CLDR's places are zone cities and nothing more.

## Open questions

* **Where it lives** — a `Localize.Name` in Localize itself, or a sibling library that depends on it. Localize already carries the data and the locale machinery, which argues for inside; a matcher is a different concern from formatting, which argues for beside.

* **What it costs a consumer to bake.** LocalizePad's nine tables are about 1 MiB of module constants for eight locales. Forty locales would be five times that, so the locale list has to be the consumer's choice and the default has to be their configured locales rather than all of CLDR.

* **Whether folding ever collides** in a name space nobody has measured. Zero collisions across LocalizePad's four name-keyed tables in all eight locales, but the builder should check at compile time and report rather than silently keeping whichever key sorted first.

* **Whether the index is a module or a term.** `use` gives compile-time constants and no run-time cost; a built struct a consumer holds is more flexible and puts the data on the heap.

## Tasks

* [ ] Decide where it lives and settle the declaration shape.

* [ ] Build the normalizer — normalize, fold, folded index — with the invalid-UTF-8 and script-restriction traps covered by tests. `LocalizePad.Name` and `LocalizePad.Text` are the working versions to lift.

* [ ] Build the index builder, keyed by the matched locale, with a compile-time collision report.

* [ ] Port one LocalizePad name space as a proof, comparing the built table byte-for-byte against the existing one.

* [ ] Port the remaining eight, and keep the byte-for-byte comparison as the test.

* [ ] Write the guide, leading with what CLDR does and does not have names for.
