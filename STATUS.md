# Status

**Status:** application, 2026-12-26

**Blocked on:** reckon ~> 0.1

LocalizePad is a Phoenix/LiveView notepad calculator, deployed rather than published: it is not a hex package, so release-tag nags do not apply to it. Functional work is planned and [TODO.md](TODO.md) tracks it.

It is the demonstration surface for the Localize family — a sheet exercises localized number, date, time, interval, duration, unit, currency and message formatting at once — so a defect found here often belongs upstream in `localize`, `calendrical`, `ex_tempo` `unity`, `almanac` or `reckon` rather than in this repository.

The next deploy waits for `reckon`, and `almanac` which it needs, to be on hex: `mix.exs` has `reckon` as a path beside this folder, which the Docker build cannot see.
