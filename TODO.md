# TODO

What is open on LocalizePad. The analysis behind an item lives in [plans/](plans/), and what shipped is in the git history rather than here.

## Open

* [ ] **Value attributes belong in one block before the first function** — 38 are defined after it across 13 files, 15 of them in `lib/localize_pad/lexicon.ex`. Elixir reads an attribute where it is used, so a mid-file constant silently partitions the module and a later edit that moves a function upward fails to compile.

* [ ] **No licence** — the repository has no `LICENSE.md`, and the standard is that all licence information lives in exactly that file. Needs a licence chosen before it can be written.

* [ ] **Japanese relative dates** — `3日前` answers `3` and `2ヶ月前` refuses. Not a parser gap: `3日` alone tokenises to a *date* (the 3rd of the month), `日` and `ヶ月` are not units, and `日前` arrives as one glued `:word` token, so the deictic has to switch `N日` from a date to a duration in the tokenizer.

* [ ] **A Japanese date is silently ignored in an almanac line** — `アムステルダムの日の出 2026年6月21日` answers 8:41, exactly what the same line answers with no date at all, while `sunrise in Amsterdam on June 21, 2026` answers 5:18. The date never binds, so every Japanese almanac line reports today. `Almanac.match/2` returns `date: nil` for the line, with or without the date, which is where to start. Found 2026-12-12.

* [ ] **A bare date in an interval picks its year independently of the other end** — `workdays from April 12 to June 15` is the moduledoc's own example and it fails once today is past April 12: the first endpoint resolves to next April (2027) and the second to this June (2026), so Tempo refuses an inverted interval. Both endpoints should resolve against one another, not each against today. Found 2026-12-11; the test and the example sheet both pass because they write the years out.

* [ ] **An interval error renders as a blank answer** — the `Tempo.IntervalEndpointsError` from the item above reaches the line with no formatted value and nothing is shown, so the reader gets neither an answer nor a reason. Every other refusal shows something.

* [ ] **Zone conversion is English only** — `6pm Sydney in Chicago` works; the German and French equivalents do not, and French reads `in` as the unit inch.

* [ ] **The unknown-place message leaks a particle** — French answers `{:unknown_place, "Reykjavík le"}` and German `"Reykjavík am"`, because the message is built from the word run. Cosmetic, and only for a place that genuinely is not found.

## Blocked

* [ ] **`mix.exs` declares `elixir: "~> 1.17"`** — an application pins `~> 1.20`, but the CI matrix deliberately tests 1.17 through 1.20, which is a library's shape. Blocked on deciding which LocalizePad is: raising the floor means trimming the matrix, and keeping the matrix means the floor is intentional.

* [ ] **`core.hooksPath` is unset** — `.githooks/pre-commit` is present and executable but nothing points git at it, so the formatting backstop does not run. Blocked on confirmation, since changing git config is not ours to run: `git config core.hooksPath .githooks`.

## Deferred

* [ ] **Split into three packages** — `almanac` for the CLDR and IANA data plus the name matcher, `reckon` for the expression engine over it, and `localize_pad` as the web app over both. Designed in [plans/three-layers.md](plans/three-layers.md); the matcher itself is surveyed in [plans/name-matching.md](plans/name-matching.md).

* [ ] **A forward relative date in Japanese and beyond a duration** — `in 2 months` and its three siblings now work; `in the second week of March` and other phrases that are not a bare duration do not.

## Done

* [x] **An almanac test no longer asks the clock** — `a Japanese name keeps its voiced consonants` pinned today's Amsterdam sunrise and so failed every day the sun moved. It now asserts what it claims, at `Almanac.match/2`: `アムステルダム` resolves to `Europe/Amsterdam`, the devoiced `アムステルタム` resolves to nothing at all. 2026-12-14.

* [x] **Say why an interval refuses** — a reversed span answered with a blank from two libraries in three shapes. Each is normalised to `{:interval, reason}` where it arrives, and every reason has a message in five locales. 2026-12-12.

* [x] **Redirect a reader who arrives on the `.fly.dev` hostname** — `:check_origin` allows only `PHX_HOST`, so the other name rendered a page that then refused every socket connection and retried forever. `LocalizePadWeb.CanonicalHost` sends them to the canonical host. 2026-12-11.

* [x] **A `with` carries no `else`** — all 25 sites in `lib/` are gone, each by fixing the shape rather than the call site: a predicate chain became a multi-clause helper, a tagged chain kept its `with` and moved the conversion into a `case`, and a second alternative became a `case` branch. 2026-12-11.

* [x] **A duration counted from today** — `in 3 days`, `3 weeks ago`, `vor 3 Tagen`, `dans 3 jours` and `hace 2 meses` are dates rather than durations, in English, German, French and Spanish. 2026-12-11.

* [x] **Every dependency requirement is `~> x.y`** — no patch pin holds a minor back, and the lock took LiveView 1.2, LiveDashboard 0.9 and dns_cluster 0.3. 2026-12-11.

* [x] **A name is matched through one normaliser** — `LocalizePad.Name`, folding accents with CLDR's `Latin-ASCII` transform as a second pass after every exact spelling has missed. 2026-12-11.

* [x] **Sheet text that is not valid UTF-8 is scrubbed at every entry point** — a damaged byte becomes U+FFFD and the line still computes, where all three entry points raised before. 2026-12-11.

* [x] **No lazy `:persistent_term` cache anywhere** — all nine are compile-time tables now. 2026-12-11.
