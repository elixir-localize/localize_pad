# TODO

What is open on LocalizePad. The analysis behind an item lives in [plans/](plans/), and what shipped is in the git history rather than here.

## Open

* [ ] **`every Monday until June` has no end** — it answers from today and does not stop at June, and `every Monday until June 2027` runs from January to December 2027. The rule wants `UNTIL` with the date the month begins.

* [ ] **`last working day of June` is refused** — `Temporal.Workdays` claims the line for its `working day` and answers `:not_a_day`, where `last weekday of June` is read. French, German and Spanish read theirs.

* [ ] **Only one position or month of several is read** — `first and third Monday of the month` answers with the first alone, `毎月第2・第4土曜日` with the second, and `every Monday in June and July` with June. `BYDAY=1MO,3MO` and `BYMONTH=6,7` say each whole, as weekday lists do now.

* [ ] **An ordinal in digits is read in English only** — `jede 2. Woche am Montag` answers every Monday, `jeden Freitag den 13.` every Friday, and `1er jour d'octobre` is refused. CLDR's `digits_ordinal` rules write each locale's form.

* [ ] **`2 días en horas` is read as a trip** — it refuses with `:no_trip`, because `días` is a stay and `en` puts it somewhere. A stay followed by a unit is a conversion.

* [ ] **A variable with a unit inside its name is not found** — `room square feet = 120` and then `room square feet * 2` answers `2 square feet`. The parser gathers a variable's name from plain words, and a unit is not one.

* [ ] **A bare `francs`, `pesos` or `kroner` is ignored** — `100 EUR in francs` answers `€100.00`, as though nothing had been asked, because several countries have one and nothing says which. A reader whose own currency it is should get that one, as `rupees` does, and anybody else should be asked which they mean.

* [ ] **A day inside a period is not read in Japanese** — `6月の最終日` and `今月の最終日` answer five dates apiece and `2026年6月の最終日` answers 28 June, all of them the *last Sunday*: `日` is CLDR's abbreviated Sunday as well as the day unit, and the recurrence matcher reads it as the weekday. Japanese writes the phrase in the reverse order — period, `の`, position — so the pass that reads the other four locales does not reach it, and a clause for the reversed order would read `今月の最終日` alone: the scanner claims a bare `6月` on its own but not when `の` follows, carving `6月の最終日` as one unparsable run. The same span work is what `月末` and `6月末` need, so all of it belongs in one change. Confident wrong dates rather than refusals, which is what makes it the first of these to do.

* [ ] **An invalid date reaches the reader as a struct** — `31st of June` and `31st day of February` answer with `%Tempo.InvalidDateError{...}` inspected into the answer column, because `LocalizePad.Refusal.message/2` has no clause for it and nothing turns an exception struct into prose. Pre-existing and not specific to a day inside a period; `32nd of June` is refused quietly, which is the behaviour this should have.

* [ ] **A month with no year explains itself in English** — `last June` and `letzter Juni` both answer "A value written to the month: Jun.", whatever the sheet's locale, because `@period_formats` renders a period from its first day and a month with no year has no first day to build. The month name alone would render it (`:MMMM` gives "Juni", "juin", "junio", 6月), and so would deciding that a bare month means the nearest one — which is what `last of June` already does with the day named. Found while reading a day inside a period; the renderer is from the change before it.

* [ ] **A relative week is the reader's week, not the calendar's** — `this week`, `next week` and `last week` refuse, alone among the periods CLDR names. The week a reader means begins on the day their own locale begins it, Sunday in `en` and Monday in `de` (`Localize.Calendar.first_day_for_locale/1` says which), while a week-precision `Tempo` is the ISO week its calendar defines. Those are different seven days, so the locale's week is an interval rather than a `Tempo` — and `LocalizePad.Value.format/2` carries `Tempo` and `Tempo.Duration` and no interval. Answering it needs the value layer to carry one, which is the same work `Tempo.Interval` has been waiting for.

* [ ] **Spanish's two-word ordinal reads as its second word** — `vigésimo primero de junio` answers **1 de junio**, because the date scanner claims `primero de junio` as a run and the `vigésimo` in front of it is dropped. CLDR spells 21 as two words in Spanish and `Lexicon.ordinal("vigésimo primero", :es)` answers `{:ok, 21}`, so the lexicon has it; what reads the line does not try two words. A confident wrong date rather than a refusal, and independent of how far the spelled range runs — it answered the same when the range stopped at five.

* [ ] **An older zone name is no place to a sunrise** — Chrome still reports India as `Asia/Calcutta`, which is not in `zone.tab`, so `sunrise` there asks for a place rather than answering for Kolkata. `priv/tz/tzdata2026f/backward` lists what each old name is called now.

## In progress

* [ ] **Split into three packages** — `almanac` for the CLDR and IANA data plus the name matcher, `reckon` for the expression engine over it, and `localize_pad` as the web app over both. Designed in [plans/three-layers.md](plans/three-layers.md); the matcher itself is surveyed in [plans/name-matching.md](plans/name-matching.md). `LocalizePad.Sky` has given up the `Almanac` name, and the time zone names are on ETS, where a miss is faster than it was; the sky's cities and the currency names have followed, and four datasets are left.

## Blocked

* [ ] **A bare per-unit reaches the answer untranslated** — `1日あたり100`, `100 per day` and `100 pro Tag` all answer `100 per-day`, the raw CLDR identifier. LocalizePad models it correctly — a `Localize.Unit` with an empty numerator and `day` as the denominator, which is what `LocalizePad.Rate` exists *not* to duplicate — and `Localize.Unit.to_string/2` answers `{:ok, "100 per-day"}` for it in every locale, where the same unit with a numerator gives "100 kilometers per hour" and "100 Kilometer pro Stunde". Blocked on Localize rendering a per-unit whose numerator is empty: the compound pattern and the denominator's own name are both already there (`en` long `[0, " per ", 1]`, `de` `[0, " pro ", 1]`, short `[0, "/", 1]`; `day` renders as "day" and "Tag"), so the fix is to apply the pattern with no first operand.

* [ ] **`18 uhr` in lower case answers 18** — `Calendrical.parse/2` reads `18 Uhr` and refuses `uhr` and `UHR`, so the hour is read as a number. The match on a pattern's literal text belongs in Calendrical.

* [ ] **A time before its day is refused** — `6 PM tomorrow` and `6 PM on June 15, 2026` give no answer, where `tomorrow at 6 PM` does.

* [ ] **An operator with no space beside a time hides it** — `5pm*2` answers 10 and `5pm+1 hour` has no answer, where `5pm + 1 hour` has.

* [ ] **Hours cannot be multiplied by a rate of pay** — `8 hours * $20/hour` has no answer, and nor has `(9am-5pm) * $20/hour`.

* [ ] **A day before `from` is not joined to the range** — `tomorrow from 9:00 to 17:00` and `morgen von 9 bis 17 Uhr` have no answer, where `tomorrow 9:00-17:00` has.

* [ ] **Some ways of writing a range are not read** — Japanese `9時から17時`, French `9h30-17h`, German `9.00-17.00 Uhr`, and `9:00-1700`. `0-24 Uhr` answers no time at all rather than a day.

* [ ] **Two ISO dates joined by a dash are subtracted** — `2026-06-15–2026-06-17` answers -44, each date read as three numbers.

* [ ] **Minutes after a spelled hour are not read** — Calendrical refuses `18 Uhr 30` and `18時30分`, and `18時半` answers 18.

* [ ] **French `18h00` is not a time to Calendrical** — `Calendrical.parse("18h00", locale: :fr)` fails, as do `18 h`, `18h` and `18 h 00`, so the gate that now reads `18 Uhr` and `18時` has nothing to offer for French. CLDR's French hour-only patterns carry no literal marker either, which is why `Almanac.HourMarkers` finds none. Blocked on Calendrical or Localize parsing the form France actually writes.

## Deferred

* [ ] **A forward relative date in Japanese and beyond a duration** — `in 2 months` and its three siblings now work; `in the second week of March` and other phrases that are not a bare duration do not.

## Done

* [x] **Punctuation beside a time or date is not part of it** — `(5pm)` and `5pm.` answered 5 and `(2026-06-15)` 2,005. `9:00-12:00, 13:00-17:00` adds the two, `6pm (Sydney)` is `6pm Sydney`, and `(9am-5pm) * 5` is 40 hours. 2026-12-26.

* [x] **A bare hour is read in a range** — `9-5pm` answered 4 and `9-17 Uhr` -8. A number is an hour where the other end is a time, and `2:30-5pm` starts in the afternoon. `5 p.m.` answered 5 and is now a time. 2026-12-26.

* [x] **`9:00-17:00` is a range** — the end was read as an offset from UTC, so it answered 9:00. A dash of any kind between two times is now a range, except where ISO 8601 or `GMT` makes it an offset. 2026-12-26.

* [x] **A fixed offset is a zone** — `6pm Chicago in GMT+2` had no answer and `6pm GMT+2` lost its offset. A date and time in a place, `June 15 at 6 PM Sydney`, is answered with its day. 2026-12-26.

* [x] **The Docker image carries the locale data** — a node that failed to download a locale read and answered its sheets in English until it restarted. A failed download now stops the build. 2026-12-26.

* [x] **A gallon is the reader's own** — `3 gallons in liters` answered with American ones in `en-GB`. CLDR says whose gallon, pint, quart, cup and fluid ounce a plain name means, and `gal`, `pt` and `qt` follow; `imperial gallons` and `US gallons` name either. 2026-12-26.

* [x] **A unit named in several words is read whole** — `3 mètres carrés en pieds carrés` converted a length, `25 degrees Celsius` was a product of degrees, English refused `square meters` and Japanese lost `平方フィート`. The tokenizer matches the longest name as text. 2026-12-26.

* [x] **A currency can be named without its country** — `100 EUR in dollars`, `pounds`, `yen` and thirteen more, in five languages, and the reader's own first: `dollars` is Australian in `en-AU`. 2026-12-26.

* [x] **A currency is read by its whole name** — `100 USD in British pounds`, `New Zealand dollars` and `Indian rupees` were refused because part of each name is a unit, a time zone or a calendar. `Token.runs/2` matches the name as typed. 2026-12-26.

* [x] **A sunrise line with digits it cannot place no longer raises** — `sunrise in Foo 1234-56-78` took the sheet down. 2026-12-26.

* [x] **`today` is the reader's day, not UTC's** — a reader in Sydney was told yesterday's date until eleven in the morning, and `now` was always UTC. The sheet now takes the moment once, on the reader's clock, and passes it to every line, trips and recurrences included. 2026-12-26.
* [x] **The suite answers the same whatever day it runs** — nine assertions in four test files moved with the nearest year, a leap day or a daylight-saving change, the first of them due to fail on 2026-12-30. Found by running the whole suite with its clock moved to dates up to March 2028. 2026-12-22.

* [x] **A day inside a period is a date** — `last day of June`, `last day of the month`, `last of this month`, `letzter Tag des Monats`, `dernier jour du mois` and `último día del mes` all refused or answered the bare period; they now answer the day they name. One pass reads `<position> [day] [of the] <period>` for every locale: the word `day` and the period are CLDR's unit identifiers rather than words written here, and the articles and genitives between them need no reading at all, only stepping over. The period may be a month the reader named, one they pointed at, or the one they are in. A line that says `every` is left for the recurrence matcher, which `every 1st of June` was not. 2026-12-16.

* [x] **A period named relative to today is a date** — `this month`, `next year`, `letztes Quartal`, `ce mois-ci`, 今四半期 and the rest of the nine phrases CLDR writes for each of the five languages all answered `:no_expression`; they now answer the period they name, written the locale's own way. Nothing is authored: the phrases come from the same `date_fields` the day names come from, and the tokenizer rejoins their words before classification because each is ordinary on its own. A value written to a period renders in the locale as well — `Juni 2026` answered English prose on a German sheet — and `Q4 2026` is no longer refused. 2026-12-16.

* [x] **`mix.exs` pins `elixir: "~> 1.20"`, and the matrix follows it** — LocalizePad is an application, so it pins the toolchain it is deployed on (Kip, 2026-12-16). The 1.17, 1.18 and 1.19 rows are gone and the three OTPs Elixir 1.20 supports remain; the README's requirements line says why. Every action and toolchain checked against its latest release in the same change and all were current. 2026-12-16.

* [x] **`core.hooksPath` points at `.githooks`** — it was already set; the item was stale. The hook is present, executable, and identical to `~/Development/localize/localize/.githooks/pre-commit` apart from the project named in a comment. 2026-12-16.

* [x] **An hour written the locale's own way is a time** — `18 Uhr`, `18時` and `午後6時` answered 18, 18 and 6; they now answer 18:00. `Calendrical.parse/2` read all three all along, so the defect was the scanner's shape filter, which now knows each locale's hour marker from CLDR's own hour-only patterns rather than from authored vocabulary. German and Japanese zone conversion with a spelled hour came with it. 2026-12-16.

* [x] **The inverted-span message says to swap the ends** — "name the years" was advising the one thing that still inverts a span, since the far end takes its year from the near one. Reworded with all four translations rewritten from their surviving halves, and a stale `fuzzy` flag cleared off the `no sunrise there that day` entry in the same files, which was marking four correct translations as unreviewed. 2026-12-16.

* [x] **A spelled day runs to thirty-one, written beside the month or with `of`** — `twenty-first of June`, `einundzwanzigster Juni` and `vingt-et-unième juin` all read now. Two defects under one item: the lexicon spelled only 1..5, and `generated_ordinals/1` downcased rather than normalised, so CLDR's soft-hyphenated German compounds would have entered the map as keys no reader can type. 2026-12-16.

* [x] **`LICENSE.md` records every licence the app carries** — Apache-2.0, with the vendored daisyUI and topbar (MIT), `priv/almanac/zone.tab` (public domain), and separately the Heroicons and Unicode data the build compiles in rather than the repository carrying. The README's `## License` no longer says the licence is unchosen. 2026-12-15.

* [x] **Value attributes sit in one block before the first function** — 24 across 11 files, 8 of them in `lexicon.ex`, each moved with the comment that explains it. The earlier count of 38 included seven HEEx assigns in templates, which are not attributes at all. 2026-12-15.

* [x] **The unknown-place message drops the date's particle** — `{:unknown_place, "Nulleparte le"}`, `"Nirgendwo am"` and `"Ningunaparte el"` came back with the particle stuck to the reader's word. A word standing immediately before a date introduces the date, in every locale; English stopped on its own only because `on` carries a role. 2026-12-15.

* [x] **A unit after German's `nach` refuses instead of answering** — `10 Meter nach Fuß` answered 33,808399 Fuß, a foot more than the conversion, because a bare unit evaluates to one of itself and the line was read as a sum. `nach` carries the "after" role by decision, so the line cannot be answered — and zone conversion turned out not to be English only at all: every locale converts with its own preposition. 2026-12-15.

* [x] **A quiet refusal shows no tooltip** — every prose line's answer cell carried `title=":no_expression"`, because the title fell back to `inspect/1` where `LocalizePad.Refusal` deliberately gives no message. A refusal the reader can act on still shows its own. 2026-12-15.

* [x] **Both ends of a span belong to the span** — each end took the year nearest today, so `workdays from April 12 to June 15` ran backwards and was refused for part of the year. The far end now takes the first year on or after the near one, in the workday count and in the duration alike; a pair with its years written out is still taken as written. 2026-12-15.

* [x] **The working week repeats** — `every workday`, `jeden Werktag`, `chaque jour ouvrable`, `cada día laborable` and `毎平日` all refused; they now give `FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR`, in both the shape where the word names the days and the shape where it qualifies a day. A line naming a longer period is still prose, and a line that says how often is no longer taken by the workday question. 2026-12-15.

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
