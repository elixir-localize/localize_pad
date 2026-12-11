# TODO

What is open on LocalizePad. The analysis behind an item lives in [plans/](plans/), and what shipped is in the git history rather than here.

## Open

* [ ] **A `with` carries no `else`** — 26 sites across `lib/` have one, and the house rule is that none does: an unmatched value already falls out of a `with` as the caller's return. Each needs its callee fixed to return a tagged tuple rather than the `else` translating at the call site, so this is 26 small changes rather than one sweep. `lib/localize_pad/inversion.ex` has four and `lib/localize_pad/trip.ex` three.

* [ ] **Value attributes belong in one block before the first function** — 38 are defined after it across 13 files, 15 of them in `lib/localize_pad/lexicon.ex`. Elixir reads an attribute where it is used, so a mid-file constant silently partitions the module and a later edit that moves a function upward fails to compile.

* [ ] **No licence** — the repository has no `LICENSE.md`, and the standard is that all licence information lives in exactly that file. Needs a licence chosen before it can be written.

* [ ] **Japanese relative dates** — `3日前` answers `3` and `2ヶ月前` refuses. Not a parser gap: `3日` alone tokenises to a *date* (the 3rd of the month), `日` and `ヶ月` are not units, and `日前` arrives as one glued `:word` token, so the deictic has to switch `N日` from a date to a duration in the tokenizer.

* [ ] **Zone conversion is English only** — `6pm Sydney in Chicago` works; the German and French equivalents do not, and French reads `in` as the unit inch.

* [ ] **The unknown-place message leaks a particle** — French answers `{:unknown_place, "Reykjavík le"}` and German `"Reykjavík am"`, because the message is built from the word run. Cosmetic, and only for a place that genuinely is not found.

## Blocked

* [ ] **`mix.exs` declares `elixir: "~> 1.17"`** — an application pins `~> 1.20`, but the CI matrix deliberately tests 1.17 through 1.20, which is a library's shape. Blocked on deciding which LocalizePad is: raising the floor means trimming the matrix, and keeping the matrix means the floor is intentional.

* [ ] **`core.hooksPath` is unset** — `.githooks/pre-commit` is present and executable but nothing points git at it, so the formatting backstop does not run. Blocked on confirmation, since changing git config is not ours to run: `git config core.hooksPath .githooks`.

## Deferred

* [ ] **Where a CLDR name matcher lives** — the matching built here (places, zones, currencies, units) looks reusable, and nothing in Elixir or elsewhere does it. Deferred until the shape is decided. Surveyed in [plans/name-matching.md](plans/name-matching.md).

* [ ] **A forward relative date in Japanese and beyond a duration** — `in 2 months` and its three siblings now work; `in the second week of March` and other phrases that are not a bare duration do not.

## Done

* [x] **A duration counted from today** — `in 3 days`, `3 weeks ago`, `vor 3 Tagen`, `dans 3 jours` and `hace 2 meses` are dates rather than durations, in English, German, French and Spanish. 2026-12-11.

* [x] **Every dependency requirement is `~> x.y`** — no patch pin holds a minor back, and the lock took LiveView 1.2, LiveDashboard 0.9 and dns_cluster 0.3. 2026-12-11.

* [x] **A name is matched through one normaliser** — `LocalizePad.Name`, folding accents with CLDR's `Latin-ASCII` transform as a second pass after every exact spelling has missed. 2026-12-11.

* [x] **Sheet text that is not valid UTF-8 is scrubbed at every entry point** — a damaged byte becomes U+FFFD and the line still computes, where all three entry points raised before. 2026-12-11.

* [x] **No lazy `:persistent_term` cache anywhere** — all nine are compile-time tables now. 2026-12-11.
