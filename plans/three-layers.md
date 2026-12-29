# Splitting LocalizePad into data, engine and app

**Status:** implemented, 2026-12-30

LocalizePad was one Phoenix application that did three separable things: it held matchable CLDR data, it evaluated a localized expression language over that data, and it presented the result as a LiveView notepad. This plan proposes making that structure explicit as three packages — `almanac` for the data, an expression engine over it, and `localize_pad` as the web app over both. Nothing about what the app does changes; only where the code lives and who else can use it.

## The shape

| Layer | Package | What it is | Depends on |
|---|---|---|---|
| Data | `almanac` | CLDR and IANA names, coordinates and the matcher that turns typed text into one of them. Loads at run time under its own supervisor. | `localize`, `unicode_transform` |
| Engine | `reckon` | Tokenizer, parser, evaluator, and the matchers that read a line as a question. | `almanac`, `calendrical`, `ex_tempo`, `ex_money`, `unity` |
| App | `localize_pad` | The LiveView notepad: sheets, sharing, examples, highlighting in the browser. | `reckon`, `phoenix` |

The dependencies run one way only. The engine never reaches back into the app, and the data layer knows nothing about expressions.

## Why this is the right cut, with evidence

The seam is not hypothetical — it already holds in the current tree, which is what makes this a restructure rather than a rewrite.

* **The core has no web dependency.** Of the 54 modules under `lib/localize_pad/`, only `Application`, which stays with the app, refers to `LocalizePadWeb` or `Phoenix` in code. The other mentions are sentences in moduledocs and comments. The web layer is 12 modules.

* **The core starts nothing.** There is no `GenServer`, `Agent`, `Supervisor`, ETS table, `:persistent_term` write or process-dictionary use anywhere in it. Everything in the supervision tree — `DNSCluster`, `Phoenix.PubSub`, the endpoint, the repo — is app infrastructure. So `reckon` can start as a library with no process of its own, and `almanac` gains exactly one, described below.

* **The core already returns errors rather than raising.** Every line of a sheet evaluates to a value or a tagged refusal, and `LocalizePad.Text.scrub/1` establishes the UTF-8 invariant at each entry point, so the no-raising rule a library must meet is already satisfied.

* **The tests are already divided.** 30 test files cover the core and 5 cover the web layer, so the suite splits along the same line as the code.

* **`highlight.ex` emits no markup.** It returns token data rather than HTML, so the one module that looked like it straddled the boundary does not.

## What goes where

### `almanac` — the data and the matching

This is the library described in [plans/name-matching.md](name-matching.md): the thing no ecosystem currently has, which is a CLDR-backed way to turn what somebody typed into the entity CLDR names.

* **Currencies** — codes, and their names in every locale. 306 currencies, 596 English names, because a currency is named differently across its history.

* **Time zones** — all 451 IANA identifiers, the 447 with a CLDR exemplar city, their countries, and the coordinates each one is anchored at.

* **Countries, and subdivisions where they exist** — 295 territories with localized names. Subdivisions are available too, through `Localize.Territory.Subdivision.subdivision_names_for/1`, so states and provinces are a "can" rather than a "cannot" — but coverage varies by country in CLDR, which is what makes it the ragged edge of this dataset.

* **Cities** — every city IANA names a zone for, in each locale, with coordinates. This is the dataset with the most obvious room to grow: CLDR has **no points of interest at all**, so anything beyond a zone's anchor city needs a source of its own.

* **Astronomical data** — the coordinates a sunrise or moon phase is computed *from*. The computation itself stays in `astro`; `almanac` holds the places, not the mathematics.

* **Units of measure** — 568 English unit names and their equivalents per locale, so `kilometre`, `Kilometer` and `キロメートル` all reach the same unit.

* **Calendars, weekdays, months and hour markers** — 17 calendar types, the day and month names each locale writes, and its word for an hour (`Uhr`, `時`), which is what a date scanner matches against.

* **Languages** — 666 localized language names, already used to read a locale a reader names in their own words.

Two modules serve all of them rather than belonging to any one:

* **`Almanac.Name`** — `normalize/1`, `fold/1` and `folded_index/1`, from the present `LocalizePad.Name`. Case folding, format-character removal, and CLDR's `Latin-ASCII` transform as a second-chance pass. Every table above is keyed and looked up through it, which is the whole point of putting them in one package: the almanac and the zone table had already drifted apart once, answering differently for `Reykjavík`, because each had its own normaliser.

* **`Almanac.Locales`** — the only place in `almanac` that resolves a locale a caller names to the id its data is kept under.

`Almanac.Text`'s `scrub/1` comes too, because the matcher depends on the UTF-8 invariant it establishes: a Unicode pattern raises on invalid input rather than failing, so the scrub is a precondition of folding rather than a presentation concern.

## Where the data comes from

`almanac` should not be a CLDR wrapper, because it already is not one. `LocalizePad.Almanac.Cities` reads `priv/almanac/zone.tab` — the IANA tzdb table — for the coordinates and country of each of 418 zones, and takes the *names* for those same zones from CLDR. So the package blends two sources today, and the design should admit that rather than hide it.

The shape that follows: a dataset is defined by what it answers, not by where it came from, and each one names its source. A zone's identifier and coordinates come from IANA, its exemplar city name from CLDR, and its boundary polygon — if ever wanted — would come from `tz_world`. A consumer asking `Almanac.Zones.resolve("Reykjavík", :de)` should not have to know which of those answered.

* **CLDR, through `localize`** — names, in every locale, for everything above. The strength of the set and the reason the matching works at all.

* **IANA tzdb** — zone identifiers, coordinates and country codes, already vendored as `priv/almanac/zone.tab` with an `@external_resource` on it. The time zone *rules* are not part of this: `priv/tz` and the `config :tz` lines stay with the app, because which time zone database runs is the host's choice and a library reads whichever one is configured.

* **Augmentation from other curated sources** — populated places and their coordinates (GeoNames, OpenStreetMap), zone boundary polygons (`tz_world`), airport codes (a hand-written table here that wants a real source), ISO subdivision codes where CLDR's coverage is thin.

A dataset may therefore join several sources rather than choose one, and that is the normal case rather than the exception (Kip, 2026-12-11). The rules it follows:

* **CLDR first.** It is the broadest set, it is localized, and it is the one we know, so a dataset starts there and augments outward rather than the other way about.

* **A source must be open and maintained.** Open so it can be redistributed, and maintained so the data does not quietly become wrong — "maintained" being a property of the upstream project, not of our copy of it.

* **Each dataset names which source answered what.** A zone's identifier and coordinates are IANA's and its exemplar city name is CLDR's, so a consumer reading the moduledoc should be able to tell which, and a consumer calling `Almanac.Zones.resolve/2` should not have to care.

* **A new dataset, or a new source for one, is a new `almanac` release.** Not a provider behaviour a consumer plugs in: that would have to let a stranger's data through the folded index and the locale fallback, and nobody has asked for it.

One consequence is easy to miss and expensive to discover late: **an open data source brings its licence into the package.** GeoNames is CC-BY 4.0 and OpenStreetMap is ODbL, both of which carry attribution and, for ODbL, share-alike obligations on derived databases. So every augmenting source has to be recorded in `LICENSE.md` with its attribution and listed in `mix.exs`'s `:licenses` as an SPDX identifier, exactly as `tempo_holidays` already does for the date-holidays data it redistributes under CC-BY-SA-3.0. That makes licence compatibility a third admission test alongside open and maintained, and it is the one that can rule a dataset out after the work is done.

The practical requirement this puts on the design is that **a dataset is addressable and independent**. A consumer who wants currency names should never cause a city table to be built. One module per dataset, each with the same lookup shape — exact match in the reader's locale, then in English where the dataset reads it, then the folded second pass — and each building only itself, on demand, for the locale asked for.

That independence is internal rather than a public extension point: it is what lets a dataset be added in a later `almanac` without disturbing the others, and what keeps the run-time loading below cheap. The unit of work is one dataset for one locale, not everything for everyone.

### `reckon` — the expression engine

* **The language** — `Lexicon`, `Lexicon.Tables` and `Lexicon.Words`, the per-locale operator words.

* **Reading a line** — `Tokenizer`, `Token`, `Parser`, `Evaluator`, `Value`, `Line`, `Sheet`, `Refusal`, `Highlight`.

* **The matchers** — `Temporal` and its eight modules (`Calendars`, `Recurrence`, `Relative`, `Scanner`, `Uncertain`, `Window`, `Workdays`, `Zones`), plus `Sky`, `Currency`, `Units`, `Trip`, `Timeline`, `Inversion`, `SalesTax`, `Finance`, `Percentage`, `Rate`.

### `localize_pad` — the app

* Everything under `lib/localize_pad_web/`, plus `Application`, `Repo`, `Mailer`, `Release`, `Telemetry` and `Gettext`.

* **`Examples`** and the `priv/examples/*.md` and `priv/samples/*.md` sheets, because demonstration content belongs to the thing doing the demonstrating.

* **`Share`** and **`JSON`**, because encoding a sheet into a URL is a property of this app's links rather than of the language.

## The decision this plan actually turns on

**Does the operator lexicon go in `almanac` or in the engine?** It is data, hand-authored per locale, and it looks at first like it belongs with the other tables. It should go in the engine.

The reason is what each package is for. `almanac` answers "what does CLDR call this, and what did the reader mean by what they typed" — a question any application can ask, whether it parses expressions or not. The lexicon answers "what does `per` mean in a LocalizePad line", which is a fact about *this* language. Putting it in `almanac` would couple the data library to its only consumer and remove the reason to publish it separately.

The test to apply to any module in doubt: could an app that never evaluates an expression use it? Cities, zones, currency names and the folder pass. The lexicon does not.

## Locale data is loaded at run time, not baked at compile time

`LocalizePad.Locales.Baked`, gone since 2026-12-26, read `Application.compile_env(:localize, :supported_locales, [:en])`, and ten compile-time tables were built from the result. That is right for an application, which owns its own configuration. It is wrong for a library, and the usual escape — a backend module the consumer defines with `use` — is **rejected**: it moves the compile-time work into the consumer's build, and it is a decade-proven maintenance burden rather than a theory (Kip, 2026-12-11, from maintaining exactly that pattern in `ex_cldr`).

So `almanac` has no `use`, no backend module and no `compile_env`. Its API is plain functions, and the locale is an argument:

```elixir
iex> Almanac.Zones.resolve("Reykjavík", :de)
{:ok, "Atlantic/Reykjavik"}
```

The data behind those functions is built at run time and owned by a supervised process, which is the same shape `localize` itself uses — its locale data sits behind `Localize.Locale.Loader` and cannot be read until its application has started, which is why every compile-time table here had to call `Application.ensure_all_started(:localize)` first.

* **A supervised process owns an ETS table.** `almanac`'s own application starts it, so a consumer who adds the dependency and does nothing has it running and supervised. It exports a `child_spec/1` for a host that would rather own it, with the dependency set to `runtime: false`, and the documentation shows both forms.

* **A dataset and locale are built on first use, through that process.** Requests serialise through it, so two processes asking for German zones at once build the table once, and a locale nobody asks for is never built.

* **The locale set becomes run-time configuration.** It can live in `runtime.exs`, change in a release without recompiling anything, and come from a request rather than a config file. `compile_env` can do none of that, and that is the real win, not just the avoidance of a pattern.

### This is not the lazy cache that was just removed

LocalizePad had nine lazy `:persistent_term` caches and they were removed in December 2026, so the distinction matters. The defect was never laziness — it was the store. Every `:persistent_term.put/2` is a system-wide garbage collection that scans each process possibly holding the old term, so a write per locale stalls the whole node while it serves requests, which is why the house rules keep `:persistent_term` for small, fixed sets of static data. ETS has no such cost, and an ETS table owned by a supervised process is the alternative those rules name.

### The one thing that must not be got wrong

**One ETS row per name, never one row per table.** A read copies the term out, so storing a locale's table as a single map under one key would copy the whole map on every lookup — far slower than the compile-time version it replaces. The engine's tokenizer offers *every word of every line* to the zone table, so the lookup has to be:

```elixir
:ets.lookup(:almanac, {:zones, :de, "reykjavik"})
```

one row per entry, with `read_concurrency: true` on the table. The ten baked tables cost about 1 MiB of module constants for eight locales. Time zones moved first and alone, on 2026-12-26, to find out what ETS costs in their place:

| Lookup | Baked | ETS |
|---|---|---|
| A word that is no zone, in English or German | 3.7 µs | 2.0 µs |
| A city in the reader's language | 0.3 to 0.4 µs | 0.4 to 0.5 µs |
| An airport code | 1.2 µs | 0.5 µs |
| A Japanese word that is no zone | 11.5 µs | 9.6 µs |

A miss is faster because every layer of names (the reader's cities, English cities, aliases, countries, airports) is merged when the rows are built, so a word costs two reads where it cost fourteen. The first question in a locale takes 1 to 8 ms to build its rows, once its locale data is loaded, and all eight locales take 541 KiB. A whole 30-line sheet takes the same 55 ms either way.

### Whose tables they are

Eight of the ten tables are `almanac`'s: zone cities, zone countries, the sky's cities, currency names, unit names, weekday and month names, calendar names and hour markers. The other two, the deictics and the recurrence words in `Lexicon.Tables`, belong to the operator lexicon and go to `reckon`, which is a library too and so cannot bake them from an application's `:supported_locales` either. It compiles them from a file of its own, as decided below.

## What is messy

* **`Temporal.Zones` mixed data and resolution.** Cut in half on 2026-12-26: the names, aliases, countries and airport codes are `LocalizePad.Almanac.Zones`, and what the engine keeps is the struct and the question it puts to Calendrical about abbreviations.

* **`Almanac` the matcher and `Almanac` the package.** The module that reads a line as a sunrise or moon-phase question had the name the data package wants. It has been `LocalizePad.Sky` since 2026-12-26, and becomes `Reckon.Sky`. The coordinates and the list of zones are data, and moved to `LocalizePad.Almanac.Cities` the same day.

* **`Gettext`** exists in both the core and the web layer. The core's has the words of an answer, such as `yes`, the refusals and the lines of a trip, so it is `Reckon.Gettext` with its translations. This said until 2026-12-26 that it was a placeholder to leave behind, which had stopped being true.

## The AST stays private

The AST is good, and that is exactly why it should not be published yet. `{:binary, :add, left, right}` and `{:temporal, {:deictic, :today}}` become a compatibility surface the moment they are documented, and every improvement to the parser then breaks consumers.

The public API is **`Reckon.calculate/2`** for one line and `Sheet`, `Line` and `Value` for a sheet (Kip, 2026-12-11). One line is the front door because it is the smallest useful thing the engine does and the one a consumer reaches for first — a bot, a CLI, a form field — where a sheet, with its variables and running totals, is what the notepad needs:

```elixir
iex> Reckon.calculate("$25/hour * 14 hours", locale: :en)
{:ok, "$350.00"}
```

Group the node modules under an ExDoc `Internals` heading, and promote the AST only once a second consumer has said what it needs from it.

## Prior art

Soulver — the app LocalizePad credits — made the same split: [SoulverCore](https://github.com/soulverteam/SoulverCore) is the engine as a Swift package, [SoulverTextKit](https://github.com/soulverteam/SoulverTextKit) adds line-by-line calculation to a text view, and the app sits on top. That the shape was arrived at independently is reassurance that the seam is in the right place.

What does not exist is an open one. SoulverCore ships as a closed-source binary framework, runs on Apple platforms only, and needs a commercial licence to use in commercial software. There is no CLDR-localized expression engine on any runtime, and no name matcher of the kind `almanac` would be, so the novelty is not the split but what is being split.

## Naming

Settled (Kip, 2026-12-11): **`almanac`** for the data, **`reckon`** for the engine, **`localize_pad`** for the app. Both new names were unclaimed on hex when checked.

They earn their keep. An almanac *is* tables of data, so the name describes the package rather than fighting it — which also dissolves the collision the two-package version had, where the data library and the sunrise matcher both wanted to be called `Almanac`. And *to reckon* is to calculate, putting the engine in the same plain-English register as `tempo`, `unity` and `astro`. `gazetteer` was free as well but names places rather than arithmetic, so it would suit a subset of `almanac` rather than the engine; `abacus`, `soroban`, `tally` and `ephemeris` are all taken.

## Migration order

Each step leaves a working application and a green suite, so none of them is a point of no return. Steps 1 to 4 happen inside this repository.

1. Rename `LocalizePad.Almanac` — the sunrise and moon matcher — to `LocalizePad.Sky` in place, so the name is free for the data package before either exists. Done, 2026-12-26. `Almanac.Cities` and `Almanac.Point` keep their names, being data already.

2. Build the supervised ETS table and move the time zone names onto it, alone. Measure a hit and a miss against the present compile-time path, where a miss is 3.8 µs. If it is too slow for a lookup per word, stop here and reconsider, with only the time zones moved. Done, 2026-12-26: a miss is 2.0 µs, so the rest follow. The table is `LocalizePad.Almanac.Table` and the names are `LocalizePad.Almanac.Zones`.

3. Move the remaining datasets into `LocalizePad.Almanac.*`, one at a time, each onto the same table and each with its tests. The engine calls them through their new names, which proves the boundary holds under the compiler before there is a second package.

4. Take the last clock read out of the engine, as described under "What it costs".

5. Extract `almanac` to its own repository with the full standard treatment: CI with the matrix and OTP-scoped cache keys, a `dependencies` job, `.githooks/pre-commit`, `STATUS.md`, `TODO.md`, `LICENSE.md` and `formatters: ["html", "markdown"]`. Publish `0.1.0` and depend on it here with `{:almanac, "~> 0.1"}`. Extracted 2026-12-26, and depended on by path until it is published.

6. Extract `reckon` the same way, with the app depending on it. Extracted 2026-12-26, and depended on from hex since 2026-12-30.

## What it costs

Three packages mean three release cycles, three changelogs and a version requirement between each pair, so a change that spans layers becomes two releases and a bump. The engine also needs to be told what "now" is. Since 2026-12-26 it is: `Sheet` takes `:reference_datetime`, reads it on the reader's clock once, and passes the moment and its date to every line. The one direct read that was left, for abbreviations such as `PST`, is gone too: they are read without a date.

Against that: the data layer is independently useful to anybody matching user input to a place, a zone, a currency or a unit, which is the finding in [plans/name-matching.md](name-matching.md); the engine becomes embeddable in a CLI, a bot, a Nerves device or an LSP; and the app shrinks to the thing it should be.

## Open questions

None at present.

## Decisions

* 2026-12-26 — **`reckon` compiles its two locale tables from a committed file**, for the languages its lexicon covers, so it needs no process (Kip). The file is `priv/reckon/words.exs`, written from CLDR by `mix reckon.generate_words`, and a test fails when it is not what CLDR has. It is not read from CLDR as the library compiles, because that depends on the host: in a project with only `:en` in `:supported_locales`, Localize answers for German with English, and the German table would be compiled as `today` and `yesterday` without an error. A language outside the lexicon reads as English, its day names included.

* 2026-12-26 — **English is not read in every dataset.** Zones, cities and calendars read English names in every locale; currencies, units, months and days of the week read the reader's own language alone, because an English name there can be another word: a French `mon` is `my`, and not Monday.

* 2026-12-26 — **The operator lexicon goes in `reckon`**, by the test above: an app that never evaluates an expression has no use for it.

* 2026-12-26 — **`zone.tab` is checked weekly against IANA**, as `priv/tz` already is, and `almanac` carries a mix task that fetches it. `mix tz.download` does not: it extracts `zone1970.tab`, which `tz` never reads and which merges zones, so 106 of the 418 cities, Amsterdam and Stockholm among them, are not in it. The check compares the country, coordinates and zone columns and ignores the comments, because IANA rewords those often and nothing here reads them.

* 2026-12-26 — **Time zones move to ETS first, and are measured before anything follows**, because the tokenizer offers them every word of every line.

* 2026-12-26 — **`almanac` requires Elixir 1.20** (Kip), and not the 1.17 a library here usually does.

* 2026-12-26 — **LocalizePad depends on `almanac` by path** (Kip) until it is published, so that the two can be developed and tested together. CI checks both out side by side.

* 2026-12-26 — **Calendrical is an optional dependency of `almanac`**, which names its modules and calls none of them, so that a consumer after currency names is not given Calendrical and Astro.

* 2026-12-26 — **The app keeps the example sheets, the samples, share links and the JSON adapter**, and `reckon` has the rest, highlighting and the timeline included, since neither emits markup. A refused line is now reported as `[:reckon, :line, :refused]`.

## Tasks

* [x] Record every data source in `LICENSE.md` with its attribution. `mix.exs` lists Apache-2.0 alone: `zone.tab` is in the public domain, which has no SPDX identifier, and the CLDR data is not in the package. 2026-12-26.

* [x] Rename `LocalizePad.Almanac` to `LocalizePad.Sky`. 2026-12-26.

* [x] Move the time zone names to one ETS table owned by a supervised process, built per locale on first use, and measure a lookup against the baked table. 2026-12-26.

* [x] Move the other six `almanac` tables into `LocalizePad.Almanac.*` and onto the same table, one at a time. The sky's cities with their coordinates (`Almanac.Cities`), the lookup they share with the zones (`Almanac.Names`), currency names (`Almanac.Currencies`), unit names (`Almanac.Units`), weekdays and months (`Almanac.Weekdays`, `Almanac.Months`), and the month and day names the date scanner looks for (`Almanac.CalendarNames`). Added on the way: the names of the calendars themselves, in every language (`Almanac.Calendars`). The last, 2026-12-26, was the word for an hour (`Almanac.HourMarkers`).

* [x] Fetch the locale data in the Docker build with `mix localize.download_locales`, so that it no longer depends on the baked tables being compiled there. 2026-12-26.

* [x] Pass one moment, on the reader's clock, from the sheet to everything that reads a date. 2026-12-26.

* [x] Remove the last clock read, in `Temporal.Zones`. No moment is passed to the tokenizer, since an abbreviation names a zone whatever the date. 2026-12-26.

* [x] Write the mix task that fetches `zone.tab`, `mix almanac.download_cities`, and add it to the weekly IANA check. 2026-12-26.

* [x] Decide how `reckon` keeps the deictic and recurrence tables, and move them to `priv/reckon/words.exs`. 2026-12-26.

* [x] Give each dataset one module and a uniform lookup, and name its source in the moduledoc. The lookup is the behaviour `Almanac.Names`, and one test holds every dataset to it. 2026-12-26.

* [x] Extract `almanac`. 2026-12-26.

* [x] Publish `almanac` 0.1.0. `reckon` depends on it from hex, and the app has it through `reckon`. 2026-12-26.

* [x] Extract `reckon`, with `Reckon.calculate/2` in front of it. 2026-12-26.

* [x] Publish `reckon` 0.1.0, and depend on it here from hex. 2026-12-30.
