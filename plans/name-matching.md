# Matching what somebody typed to the thing CLDR names

**Status:** draft, 2026-12-11

The matcher described here is the core of the `almanac` package proposed in [three-layers.md](three-layers.md); this document is the survey and the folding rules, that one is the packaging.

Every app that takes a name from a person has to turn it into an identifier — a unit, a currency, a country, a time zone, a city, a calendar, a month, a weekday. LocalizePad has now built that matching nine times over, and the ninth was the same twenty lines as the first. The matching is not specific to this app, CLDR supplies the data for most of what people name, and nothing in the Elixir ecosystem offers the reverse direction. This is a proposal to build it once and contribute it.

## Whether it has been built already

Surveyed 2026-12-11. The prior art is fragmented **by domain and never by mechanism**, which is the opening.

* **CLDR and ICU are forward-only.** ICU parses unit *identifiers* — `MeasureUnit::forIdentifier` validates `furlong-per-nanosecond` — and [its headers state that long unit identifiers are unsupported](https://searchfox.org/mozilla-central/source/intl/icu/source/i18n/unicode/measunit.h). [Babel's `get_unit_name`](https://zoo.cs.yale.edu/classes/cs458/lectures/venv/lib/python3.12/site-packages/babel/units.py) goes identifier to localized name with no inverse. The reverse direction is missing at the source, not only in Elixir.

* **Python's attempts are all country-shaped.** [`pycountry.countries.search_fuzzy/1`](https://pypi.org/project/pycountry) answers a *list* rather than a code, so `search_fuzzy("England")` returns the United Kingdom among others; [`countrynames`](https://pypi.org/project/countrynames/), [`countryguess`](https://pypi.org/project/countryguess/) and [`countrywrangler`](https://countrywrangler.readthedocs.io/en/latest/normalize/country_name/) do the same job, and the last documents its fuzzy path as about 100 times slower than a plain lookup.

* **Elixir has data packages and no matcher.** [`countriex`](https://github.com/gvl/countriex) ports the Ruby Countries gem with ISO 3166, 4217 and E.164; [`beamlab_countries`](https://readme.hex.pm/beamlab_countries/1.0.8) filters by attribute; `i18n_timezones` carries localized names for 152 zones in 36 locales. `ex_cldr` and Localize are forward. Nothing takes free text and resolves it.

* **The closest real analog is Python's `dateparser`.** It harvests CLDR JSON for over 200 locales into [per-locale dictionaries](https://dateparser.readthedocs.io/en/master/_modules/dateparser/languages/locale.html), keeps multi-word forms as single tokens, and carries [an explicit `_weekday_month_conflicts` table](https://dateparser.readthedocs.io/en/stable/_modules/dateparser/languages/dictionary.html) for a token that is both a weekday and a month abbreviation. That is independent confirmation of the collision this app hit with Japanese `月`, which is both Monday and the month counter. Its architecture differs instructively: it rewrites a matched token to canonical English and parses that, where we resolve straight to an identifier.

Two lessons carry over. The mechanism is what is missing, so the contribution is a mechanism and not another data package. And everyone who reached for fuzzy matching paid for it in the API shape or in speed, which is the argument for keeping fuzzy out of the lookup altogether.

## Why it is worth contributing rather than keeping

* **Localize holds the data and exposes only the forward direction.** `Localize.Unit.display_name/2` gives the name for an identifier, per locale and per style. `Localize.Unit` offers `known_categories/0`, `known_units_by_category/0` and `known_usages/0`; nothing maps a name back to a unit. The same is true of territories, currencies and zones.

* **So every consumer builds the reverse index itself**, and gets a different subset of it right. LocalizePad's nine tables are locale-aware, strip CLDR's format characters, fold accents as a second pass and match names that span several words. An app that writes its own will get some of that and not the rest, and will not know which.

* **The hard parts are not obvious, and two of the three standard answers are wrong.** See the folding section below: the canonical ICU recipe and collation at primary strength both silently destroy meaning in five scripts, while CLDR's `Latin-ASCII` transform is correct and almost nobody reaches for it.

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
| Calendars | 17 | not measured | Likely |
| Months and weekdays | per calendar | per calendar and width | Yes |
| Points of interest | none | none | **No — CLDR has none** |

Territory and zone coverage is the strong case: 295 countries and 447 of 451 zones carry a localized name in every locale CLDR ships, and the counts hold up in `de` and `ja` (295 territories, 304 currencies, 642 and 645 language names). The calendar row is the one gap in this survey: CLDR knows 17 calendar types, and whether each carries a localized display name was not measured.

Points of interest are the weak case and should be said out loud rather than discovered. CLDR's only places are time-zone exemplar cities — 447 of them worldwide, chosen to name a zone rather than to be a gazetteer. LocalizePad's almanac matches places against exactly those, which is why `sunrise in York` answers nothing while `sunrise in New York` works. A facility built on CLDR should offer places as *zone cities*, name that limit, and leave a real gazetteer to a consumer that brings its own data.

## What the matching consists of

The same seven things every time, pulled out of what LocalizePad now does.

* **A reverse index per locale**, built at compile time from the forward names. Not lazily at run time: a lazy cache keyed by the locale CLDR *matched* while holding a value built from the locale *given* poisons itself, which is the defect that started this work.

* **Normalization** — case folding, trimming, and dropping the format characters CLDR writes into names. The German exemplar city for `Atlantic/Reykjavik` is `Reykja<U+00AD>vík`, with a soft hyphen nobody types.

* **Accent folding as a second pass only**, after every exact spelling in every locale has missed, so a name that matches exactly is never answered by somebody else's near-miss. Spanish has 87 accented city keys; the Spanish name for Reykjavik is `Reikiavik` and the French is `Reykjavik`.

* **A locale fallback chain** — the reader's own names first, then English, because half the world's software prints the IANA zone name and the ISO currency code, and a pasted booking confirmation does not switch locale first.

* **Multi-word names** — `New Salem, Dakota del Norte` is one name. It cannot be bounded by a word count: the longest names run to five words and carry commas, parentheses, hyphens and apostrophes. Bound the run by the longest name in the table, in characters.

* **Morphology, per language and per name space** — a unit pluralizes, a city does not. This stays a hook the consumer supplies rather than something the facility knows.

* **A closed rule** — a candidate spelling is accepted only if it is itself a known name, so an ordinary word is never promoted to an identifier. No trailing-s stripping, no prefix matching, no fuzzy.

## Folding: the recipe everybody writes is wrong, and CLDR already ships the right one

This is the part a consumer cannot derive and the strongest reason to use a library rather than write three lines of Unicode. Measured 2026-12-11, with every transform result verified against ICU 79 through `uconv`.

**The canonical ICU recipe destroys meaning in five scripts.** `NFD; [:Nonspacing Mark:] Remove; NFC` is the recipe everybody reaches for, and every one of these phonemic marks is category `Mn`, so it removes them all.

| Mark | Category | Distinguishes |
|---|---|---|
| Kana dakuten U+3099 | Mn | ダ from タ |
| Kana handakuten U+309A | Mn | パ from ハ |
| Devanagari nukta U+093C | Mn | ज़ (za) from ज (ja) |
| Arabic shadda U+0651 | Mn | a doubled consonant |
| Hebrew dagesh U+05BC | Mn | בּ from ב |
| Latin acute U+0301 | Mn | é from e |
| Latin diaeresis U+0308 | Mn | ü from u |

**Collation at primary strength is wrong too**, which is the surprise, because it is the standards-based answer and `Localize.Collation` already offers it through `strength: :primary` and `ignore_accents: true`. Kana voicing is a secondary difference in the Unicode Collation Algorithm, so primary strength equates a word with a non-word.

| Pair | UCA primary | Wanted |
|---|---|---|
| `Zürich` / `Zurich` | equal | equal |
| `Bogotá` / `Bogota` | equal | equal |
| `アムステルダム` / `アムステルタム` | **equal** | differ |
| `ジャカルタ` / `シャカルタ` | **equal** | differ |
| `Reikiavik` / `Reykjavik` | differ | differ |

**So the fold has to be restricted by script**: a combining mark is dropped only where it sits on a Latin letter, and every other script keeps its marks and is matched by the exact pass alone. As a Unicode transform ruleset that is one line, and it does the right thing — verified against ICU 79 through `uconv`.

```text
::NFD; [:Latin:] { [:Mn:] > ; ::NFC;
```

**But CLDR already ships a better ruleset, which is what this app now uses.** The `Latin-ASCII` transform is script-restricted by construction — non-Latin text passes through untouched — and it handles everything the rule above misses, because it carries explicit mappings for letters that have no canonical decomposition.

| Input | `[:Latin:] { [:Mn:]` | CLDR `Latin-ASCII` |
|---|---|---|
| `Zürich` | `Zurich` | `Zurich` |
| `Łódź` | `Łodz` | `Lodz` |
| `ß` | `ß` | `ss` |
| `Ø` | `Ø` | `O` |
| `æ` | `æ` | `ae` |
| `İstanbul` | `Istanbul` | `Istanbul` |
| `Coeur d’Alene` | `Coeur d’Alene` | `Coeur d'Alene` |
| `There<NBSP>and` | `There<NBSP>and` | `There and` |
| `アムステルダム` | unchanged | unchanged |
| `ज़` | unchanged | unchanged |

The apostrophe and no-break-space rows matter here in particular: 26 of the app's city keys carry `’`, which nobody types. `Latin-ASCII` also reads Vietnamese and Turkish the way a person would write them in ASCII — `Đà Nẵng` to `Da Nang`, `Diyarbakır` to `Diyarbakir`.

The one risk of a more aggressive fold is collision, so it was measured rather than assumed: `Latin-ASCII; Lower` over **all 7,820 keys** in the app's four name-keyed tables across all eight locales yields **7,818 distinct folded keys and zero collisions** — no folded key maps to two identifiers.

And we already implement it. [`unicode_transform`](https://hex.pm/packages/unicode_transform) 1.2.0 exposes it as `Unicode.Transform.transform(text, from: :latin, to: :ascii)`; its only runtime dependency is `unicode_set`, which this project already had. Its own test asserts that non-Latin text passes through unchanged, and its German expectations (`muß` to `muss`, `gleichermaßen` to `gleichermassen`) match ICU exactly.

Adopted here on 2026-12-11, which reached 635 table keys the hand-rolled fold could not: `st. john’s`, `n’djamena` and `lower prince’s quarter` among the cities, and 106 currency names per locale whose date ranges carry an en dash. Two notes for anyone lifting this. `Latin-ASCII` is the identity on every printable ASCII character, so an ASCII fast path in front of it is both correct and worth keeping — it holds the common case at 0.5 µs against 6 µs through the transform. And the transform raises a `FunctionClauseError` rather than failing on bytes that are not valid UTF-8, so the scrub and a `String.valid?/1` guard are prerequisites, not refinements.

Three consequences for the facility. The fold is CLDR's `Latin-ASCII` rather than anything hand-rolled, so what `LocalizePad.Name.fold/1` contributes is the guards around it — the ASCII fast path, the validity check and the normalization — and not a folding algorithm of its own. The `fold:` option stays per name space, and its default must be no folding rather than folding — a consumer who does not think about it should get exact matching, not silent corruption. And collation stays the right tool for *sorting* a name list, which is what it is for; it is simply not a matching key.

## The other traps

* **A Unicode pattern raises on invalid UTF-8** rather than failing. `String.replace(name, ~r/\p{Cf}/u, "")` raises `ArgumentError` on text pasted from another encoding, and so does `:unicode.characters_to_nfd_binary/1` by answering an error tuple that `String.graphemes/1` then chokes on. Matching sits on a render path, so every entry point needs the text scrubbed first — `LocalizePad.Text.scrub/1` is the working version.

* **The locale a table is keyed by is the locale CLDR matched**, not the one the caller named. `Localize.Locale.cldr_locale_id_from/1` is a matcher, so `:ru`, `:it` and `:"zh-Hant"` all answer `:en`, and its codomain includes `:und`, which `Localize.supported_locales/0` appends and a configured locale list does not.

* **One name can belong to two name spaces.** Japanese `月` is both Monday and the month counter, so `11月` must spend the month's words before anything matches a weekday. `dateparser` carries a conflict table for the same reason, so this is intrinsic rather than a quirk of our tokenizer.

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

`use` builds the tables at compile time into module constants, so there is no process, no cache and no run-time write. The things a consumer supplies are the name source, the identifier list, the scripts to fold and the optional morphology; everything else is the same for every name space in the data table above.

## What stays out

* **Fuzzy matching, edit distance and did-you-mean.** The rule is exact, then folded, then nothing. The prior art is the argument: the libraries that went fuzzy return a list instead of an answer, or run two orders of magnitude slower. A suggestion facility is a separate thing and must not be able to answer a lookup.

* **Transliteration.** `Reikiavik` resolves because Spanish CLDR says so, not because anything transliterated it.

* **A gazetteer.** See the data table: CLDR's places are zone cities and nothing more.

## Open questions

* **Where it lives** — a `Localize.Name` in Localize itself, or a sibling library that depends on it. Localize already carries the data and the locale machinery, which argues for inside; a matcher is a different concern from formatting, which argues for beside.

* **What it is called.** It should be named for the mechanism rather than a domain. The prior art is unanimous here: `pycountry`, `countriex` and `i18n_timezones` each re-implemented the mechanism for one domain and none of them is reusable by the others, so a domain name would hide the one property that makes this worth sharing.

* **What it costs a consumer to bake.** LocalizePad's nine tables are about 1 MiB of module constants for eight locales. Forty locales would be five times that, so the locale list has to be the consumer's choice and the default has to be their configured locales rather than all of CLDR.

* **Whether folding ever collides** in a name space nobody has measured. Zero collisions across LocalizePad's four name-keyed tables in all eight locales, but the builder should check at compile time and report rather than silently keeping whichever key sorted first.

* **Whether the index is a module or a term.** `use` gives compile-time constants and no run-time cost; a built struct a consumer holds is more flexible and puts the data on the heap.

## Tasks

* [ ] Decide where it lives and what it is called, and settle the declaration shape.

* [x] Fold with CLDR `Latin-ASCII` via `unicode_transform` rather than a hand-rolled rule. 2026-12-11.

* [ ] Build the normalizer — normalize, fold, folded index — with the invalid-UTF-8 trap covered by tests. `LocalizePad.Name` and `LocalizePad.Text` are the working versions to lift; the fold itself comes from `unicode_transform`.

* [ ] Build the index builder, keyed by the matched locale, with a compile-time collision report.

* [ ] Port one LocalizePad name space as a proof, comparing the built table byte-for-byte against the existing one.

* [ ] Port the remaining eight, and keep the byte-for-byte comparison as the test.

* [ ] Write the guide, leading with the folding tables. They are what a reader cannot derive, the place where the standards actively mislead, and the reason to take the library rather than write `NFD; Mn Remove; NFC` like everybody else.
