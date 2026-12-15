# TODO

What is open on LocalizePad. The analysis behind an item lives in [plans/](plans/), and what shipped is in the git history rather than here.

## Open

* [ ] **Value attributes belong in one block before the first function** — 38 are defined after it across 13 files, 15 of them in `lib/localize_pad/lexicon.ex`. Elixir reads an attribute where it is used, so a mid-file constant silently partitions the module and a later edit that moves a function upward fails to compile.

* [ ] **No licence** — the repository has no `LICENSE.md`, and the standard is that all licence information lives in exactly that file. Needs a licence chosen before it can be written.

* [ ] **A bare date in an interval picks its year independently of the other end** — `workdays from April 12 to June 15` is the moduledoc's own example and it fails once today is past April 12: the first endpoint resolves to next April (2027) and the second to this June (2026), so Tempo refuses an inverted interval. Both endpoints should resolve against one another, not each against today. Found 2026-12-11; the test and the example sheet both pass because they write the years out.

* [ ] **A unit name reaches the answer untranslated** — `1日あたり100` answers `100 per-day`, and so do `100 per day` in English and `100 pro Tag` in German. The rate is right and the name is a raw CLDR identifier rather than anything a reader of any of the three would write.

* [ ] **A quiet refusal shows its atom as a tooltip** — every prose line's answer cell carries `title=":no_expression"`, so hovering any line of prose on any sheet shows a raw Elixir atom. `Refusal` deliberately gives `:no_expression` no message, and the title falls back to the atom rather than to nothing.

* [ ] **`last day of the month` has no reading** — five tokens with no month name in them (`word(last) unit(day) keyword(of) word(the) unit(month)`), where `last of June` now works because a month is named. It needs a relative month, which `this month` and `next month` want too, and the German, French, Spanish and Japanese forms all refuse alongside it.

* [ ] **A spelled day stops at `fifth`** — `twenty-first of June` is not read, because `generated_ordinals/1` spells only `@ordinal_positions`, which is 1..5. The written forms (`21st of June`) have no such bound.

* [ ] **A working day has no recurrence rule of its own** — `every workday`, `jeden Werktag`, `chaque jour ouvrable` and `cada día laborable` all refuse, in every locale and always have. The rule is `FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR`, and it needs two shapes: a bare weekday word with no unit beside it (`every workday`), and a weekday word qualifying a period (`chaque jour ouvrable`). `LocalizePad.Lexicon.weekday?/2` already reads the word in all five locales, and `last weekday of every month` already uses that expansion.

* [ ] **Zone conversion is English only** — `6pm Sydney in Chicago` works; the German and French equivalents do not, and French reads `in` as the unit inch.

* [ ] **The unknown-place message leaks a particle** — French answers `{:unknown_place, "Reykjavík le"}` and German `"Reykjavík am"`, because the message is built from the word run. Cosmetic, and only for a place that genuinely is not found.

## Blocked

* [ ] **`mix.exs` declares `elixir: "~> 1.17"`** — an application pins `~> 1.20`, but the CI matrix deliberately tests 1.17 through 1.20, which is a library's shape. Blocked on deciding which LocalizePad is: raising the floor means trimming the matrix, and keeping the matrix means the floor is intentional.

* [ ] **`core.hooksPath` is unset** — `.githooks/pre-commit` is present and executable but nothing points git at it, so the formatting backstop does not run. Blocked on confirmation, since changing git config is not ours to run: `git config core.hooksPath .githooks`.

## Deferred

* [ ] **Split into three packages** — `almanac` for the CLDR and IANA data plus the name matcher, `reckon` for the expression engine over it, and `localize_pad` as the web app over both. Designed in [plans/three-layers.md](plans/three-layers.md); the matcher itself is surveyed in [plans/name-matching.md](plans/name-matching.md).

* [ ] **A forward relative date in Japanese and beyond a duration** — `in 2 months` and its three siblings now work; `in the second week of March` and other phrases that are not a bare duration do not.

## Done

* [x] **A position no month can hold is refused** — `21st Monday` and `6th Thursday of November` answered with an empty set of dates. The bound is the first to the fifth and the last to the fifth-last, refused as a clause of its own so it cannot fall through to a rule that drops the ordinal; a date carrying a weekday it cannot honour is refused with it, where `21st Monday` had answered with the 21st. 2026-12-15.

* [x] **`last of June` names the last day** — it answered with the bare month before. The day arrives as -1, counted from the end, and the year is chosen by measuring each candidate against its own last day, so February gives the 28th in 2027 and the 29th in 2028. 2026-12-15.

* [x] **A day of the month can be written with `of`** — `1st of June`, `the 1st of June`, `1st of June 2027`, `first of June` and `second of June` all answer what `1st June` answers. The three pieces are joined in the tokenizer, so the result is the token the date scanner already built and the year, formatting and arithmetic come with it. 2026-12-15.

* [x] **A regional locale generates its language's spelled ordinals** — `en-GB` and `en-AU` carry no RBNF of their own, so `ordinal_formats/1` found no rule sets and built nothing; it falls back to the language, and their recurrence tables now match English's in every key. 2026-12-15.

* [x] **A written ordinal is no longer a weight** — `1st`, `21st` and `31st` were read as stone in every locale, so `1st Monday` refused in `en-GB` and `1st of June` and `31st June` refused everywhere. The suffix is taken back from the unit when it is written flush against the digits and is the one English gives that number, so `10st` and `1 st` are still weights. 2026-12-15.

* [x] **A period is read in the sheet's own locale** — `find_period/2` was given the tag as it stands where every other lexicon lookup goes through `lexicon_locale/1`, so `every second week` was read in `en` and `ja` alone and the sheet's default `en-GB` read neither. 2026-12-15.

* [x] **A two-word marker reads the article forms** — `tous les mois`, `toutes les deux semaines` and `todos los meses` answer; `tous` and `todos` are "every" only with the article, so the pair is one lexicon marker and nothing is stepped over. 2026-12-15.

* [x] **Occurrences can be spaced out in words** — `every other week`, `every second week`, `every third day`, `jeden zweiten Monat`, `alle zwei Wochen` and `cada dos meses` all compile to an `INTERVAL`, and `every second week` no longer answers `604,800 square-second`. All but one form comes from CLDR: the locale's spelling of the number and of the position, German's cases and Spanish's genders included. Only English's `other` is authored. Japanese writes marker, period and interval as one word, so `隔週` and its three siblings are paired beside `毎週`. 2026-12-15.

* [x] **A period repeats when the line says `every`** — `every day`, `every week`, `every month`, `every year`, `every quarter` and `every decade` compile to a frequency, and a count in front of the period spaces the occurrences out: `every 2 weeks`, `every 6 months`. The period is CLDR's unit identifier rather than a word written here, so `jeden Monat`, `chaque mois` and `cada mes` work with nothing authored; Japanese joins the marker to the period, so `毎月` and its three siblings are paired in the lexicon beside the markers. Nothing shorter than a day, and a weekday or a position still wins. 2026-12-15.

* [x] **A month is no longer a Monday** — a trailing `st`, `nd`, `rd` or `th` was trimmed off every word before a weekday or month name was looked up, so `month` became `mon`, CLDR's abbreviation for Monday. Every phrase naming a month but no weekday found one: `every month` answered five *weekly* dates, `last month` and `first month` the last and first Monday of each month, and `last day of the month` the last Monday rather than the last day. The trim is gone — no locale writes a name with an ordinal suffix, so it could never help, and the suite passed unchanged without it. 2026-12-15.

* [x] **A lone unit is no longer one of itself** — `{:unit, name}` means one of that unit, which is what lets `3 meters` be `3 × meter` with no quantity node in the tree; at the *root* of a line it answered for any word in the vocabulary, so `week` answered "1 week", `Woche` "1 Woche" and `分からない` — "I don't understand" — "1 分". The parser now refuses a bare unit root as the prose it is. A conversion is a `{:convert, _, _}` node and is untouched, so `metres to feet` still answers the factor. 2026-12-15.

* [x] **Japanese relative dates** — `3日前`, `3日後`, `2週間前`, `2ヶ月前`, `1年前` and the rest now count from today. Two causes: the unit index dropped every name shorter than three characters, a rule about alphabetic scripts that cost Japanese 44 of its 230 names and the whole of its time vocabulary; and ICU's dictionary returns `日前`, `日後`, `年前` and `年後` as single words, which the tokenizer now splits back into a unit and a direction. `ヶ月` and its three other spellings were added as orthographic variants of CLDR's `か月`. 2026-12-15.

* [x] **A Japanese date binds** — the scanner's CJK candidate span began at the kanji before the date, so `東京 2026年6月21日` was carved whole and `日の出2026年6月21日` as `出2026年6月21日`, neither of which parses. The span now begins at the digit. Era dates worked for the first time in the same change: `parse_era/3` asked for CLDR's `:japanese` calendar type where a module is required, so every era date had failed twice and reached the reader as a bare number. 2026-12-14.

* [x] **An almanac test no longer asks the clock** — `a Japanese name keeps its voiced consonants` pinned today's Amsterdam sunrise and so failed every day the sun moved. It now asserts what it claims, at `Almanac.match/2`: `アムステルダム` resolves to `Europe/Amsterdam`, the devoiced `アムステルタム` resolves to nothing at all. 2026-12-14.

* [x] **Say why an interval refuses** — a reversed span answered with a blank from two libraries in three shapes. Each is normalised to `{:interval, reason}` where it arrives, and every reason has a message in five locales. 2026-12-12.

* [x] **Redirect a reader who arrives on the `.fly.dev` hostname** — `:check_origin` allows only `PHX_HOST`, so the other name rendered a page that then refused every socket connection and retried forever. `LocalizePadWeb.CanonicalHost` sends them to the canonical host. 2026-12-11.

* [x] **A `with` carries no `else`** — all 25 sites in `lib/` are gone, each by fixing the shape rather than the call site: a predicate chain became a multi-clause helper, a tagged chain kept its `with` and moved the conversion into a `case`, and a second alternative became a `case` branch. 2026-12-11.

* [x] **A duration counted from today** — `in 3 days`, `3 weeks ago`, `vor 3 Tagen`, `dans 3 jours` and `hace 2 meses` are dates rather than durations, in English, German, French and Spanish. 2026-12-11.

* [x] **Every dependency requirement is `~> x.y`** — no patch pin holds a minor back, and the lock took LiveView 1.2, LiveDashboard 0.9 and dns_cluster 0.3. 2026-12-11.

* [x] **A name is matched through one normaliser** — `LocalizePad.Name`, folding accents with CLDR's `Latin-ASCII` transform as a second pass after every exact spelling has missed. 2026-12-11.

* [x] **Sheet text that is not valid UTF-8 is scrubbed at every entry point** — a damaged byte becomes U+FFFD and the line still computes, where all three entry points raised before. 2026-12-11.

* [x] **No lazy `:persistent_term` cache anywhere** — all nine are compile-time tables now. 2026-12-11.
