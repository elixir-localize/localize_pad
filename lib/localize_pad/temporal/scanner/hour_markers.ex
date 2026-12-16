defmodule LocalizePad.Temporal.Scanner.HourMarkers do
  @moduledoc false

  # The word a locale writes an hour with, for every supported locale, built
  # when this module compiles.
  #
  # `18:00` is recognised everywhere because a colon between digits is a shape
  # no locale has to declare, and `6 PM` because the day period is written in
  # ASCII. A locale's own spelling of a bare hour is neither: German writes
  # `18 Uhr` and Japanese `18時`, and both were read as the plain number 18 —
  # an answer, not a refusal, and off by the whole meaning of the line.
  #
  # CLDR carries the word as a literal inside its hour-only patterns, so
  # nothing is authored here: German's `:Bh` is `h 'Uhr' B` and Japanese's is
  # `BK時`. Taking only the patterns that have an hour and no minute is what
  # keeps the marker to the bare-hour forms; a pattern with minutes in it
  # writes the separator instead, which `@clock_time` already covers.
  #
  # Of the baked locales only German and Japanese have one. English, French
  # and Spanish have none, which is correct for the first and third — they
  # write `6 PM` and `18:00` — and a gap for French, whose `18h00` Calendrical
  # cannot parse in any case. See `TODO.md`.

  # Every locale `Localize.Locale.cldr_locale_id_from/1` can answer with, which
  # is wider than the configured `:supported_locales`. See
  # `LocalizePad.Locales.Baked`.
  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read, and at compile time
  # nothing has started it.
  {:ok, _started} = Application.ensure_all_started(:localize)

  # An hour, then the marker, with space allowed between: `18 Uhr` and `18時`
  # alike. The digit is what makes it a time rather than the word on its own.
  @markers (for locale <- @locales, into: %{} do
              {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

              markers =
                case Localize.Locale.get(locale, [
                       :dates,
                       :calendars,
                       :gregorian,
                       :available_formats
                     ]) do
                  {:ok, formats} when is_map(formats) ->
                    formats
                    |> Enum.filter(fn {key, pattern} ->
                      name = Atom.to_string(key)

                      is_binary(pattern) and String.match?(name, ~r/[hHKk]/) and
                        not String.match?(name, ~r/m/)
                    end)
                    |> Enum.flat_map(fn {_key, pattern} ->
                      # Text in single quotes is literal by CLDR's rules, and
                      # so is any character that is not a pattern letter —
                      # which is how `Uhr` and `時` are each carried.
                      quoted =
                        ~r/'([^']+)'/u
                        |> Regex.scan(pattern)
                        |> Enum.map(&Enum.at(&1, 1))

                      bare =
                        pattern
                        |> String.replace(~r/'[^']*'/u, " ")
                        |> String.graphemes()
                        |> Enum.chunk_by(&String.match?(&1, ~r/^[a-zA-Z]$/))
                        |> Enum.reject(fn [grapheme | _rest] ->
                          String.match?(grapheme, ~r/^[a-zA-Z]$/)
                        end)
                        |> Enum.map(&Enum.join/1)

                      quoted ++ bare
                    end)
                    # A pattern's literal may carry the punctuation around it
                    # — Japanese's `BK時 (E)` gives `時 (` — so each is split
                    # into words and the punctuation dropped.
                    |> Enum.flat_map(&String.split(&1, ~r/[\s\p{P}]+/u))
                    |> Enum.reject(&(&1 == ""))
                    |> Enum.uniq()
                    # A marker of one Latin letter would match inside any word
                    # that holds it, and no baked locale has one: French's
                    # `h`, which would be the case to worry about, is not in
                    # CLDR's hour-only patterns at all.
                    |> Enum.reject(&String.match?(&1, ~r/^[a-zA-Z]$/))

                  _other ->
                    []
                end

              {id, markers}
            end)

  @doc false
  @spec get(LocalizePad.Locales.locale()) :: [String.t()]
  def get(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@markers, id, [])
      {:error, _reason} -> []
    end
  end
end
