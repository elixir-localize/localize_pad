defmodule LocalizePad.Temporal.Scanner.CalendarNames do
  @moduledoc false

  # Month and weekday names for every supported locale, built when this module
  # compiles. They are what the scanner tests a candidate span against, so the
  # scanner works in every locale without a word of it being authored here.
  #
  # The list was read from CLDR on first use and kept in `:persistent_term`.
  # Every write there collects the whole node, and a lazy cache does one per
  # locale while requests are being served, so the names are built here
  # instead — they do not change for a given CLDR version.
  #
  # A locale outside `:supported_locales` reads an empty list, which is what a
  # locale CLDR had no data for already did. The locale of a sheet is
  # validated against that set, so nothing else reaches this.
  # Every locale `Localize.Locale.cldr_locale_id_from/1` can answer with, which
  # is wider than the configured `:supported_locales`. See
  # `LocalizePad.Locales.Baked`.
  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read, and at compile time
  # nothing has started it.
  {:ok, _started} = Application.ensure_all_started(:localize)

  @names (for locale <- @locales, into: %{} do
            # Keyed by the same normalised id `get/1` looks up, so a caller's
            # atom, string or language tag cannot miss a locale that is here.
            {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

            names =
              [Localize.Calendar.months(locale), Localize.Calendar.days(locale)]
              |> Enum.flat_map(fn
                {:ok, %{format: format}} ->
                  format
                  |> Map.take([:wide, :abbreviated])
                  |> Map.values()
                  |> Enum.flat_map(&Map.values/1)
                  # Narrow forms are single letters and would match almost any
                  # word, so they are left out of the widths taken above;
                  # anything else too short is dropped here for the same
                  # reason.
                  |> Enum.filter(&(is_binary(&1) and String.length(&1) >= 3))

                _other ->
                  []
              end)
              |> Enum.map(&String.downcase/1)
              |> Enum.uniq()
              # Longest first, so a containment test cannot match `Mar` inside
              # `March` and stop early on the shorter name.
              |> Enum.sort_by(&(-String.length(&1)))

            {id, names}
          end)

  @doc false
  @spec get(LocalizePad.Locales.locale()) :: [String.t()]
  def get(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@names, id, [])
      {:error, _reason} -> []
    end
  end
end
