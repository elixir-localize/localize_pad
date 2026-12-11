defmodule LocalizePad.Temporal.Recurrence.Names do
  @moduledoc false

  # Weekday and month names for every supported locale, keyed by the
  # lower-cased name and built when this module compiles.
  #
  # They used to be read from CLDR on first use and kept in `:persistent_term`.
  # Every write to `:persistent_term` is a system-wide garbage collection, and
  # a lazy cache does one per locale while the node is serving requests. The
  # names do not change for a given CLDR version, so they belong in the module
  # instead.
  #
  # The set is `:supported_locales`, which is compile-time configuration and
  # so is exactly the set of locales a sheet can be written in. A locale
  # outside it reads an empty map and its phrases do not match — which is what
  # the lazy cache already did for a locale CLDR had no data for.
  # Every locale `Localize.Locale.cldr_locale_id_from/1` can answer with, which
  # is wider than the configured `:supported_locales`. See
  # `LocalizePad.Locales.Baked`.
  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read — and at compile time
  # nothing has started it. This is the start-order dependency rule: a module
  # that reaches a library's data while it compiles starts that library itself.
  {:ok, _started} = Application.ensure_all_started(:localize)

  @names (for locale <- @locales,
              {kind, data} <- [
                {:days, Localize.Calendar.days(locale)},
                {:months, Localize.Calendar.months(locale)}
              ],
              into: %{} do
            # Keyed by the same normalised id `get/2` looks up, so a caller's
            # atom, string or language tag cannot miss a locale that is here.
            {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

            wide_and_abbreviated =
              case data do
                {:ok, %{format: format}} -> Map.take(format, [:wide, :abbreviated])
                _other -> %{}
              end

            names =
              wide_and_abbreviated
              |> Map.values()
              |> Enum.flat_map(fn width ->
                Enum.map(width, fn {index, name} -> {String.downcase(name), index} end)
              end)
              |> Map.new()

            # `Mondays` as well as `Monday`, since a reader writes both.
            with_plurals =
              Enum.reduce(names, names, fn {name, index}, accumulated ->
                Map.put_new(accumulated, name <> "s", index)
              end)

            {{id, kind}, with_plurals}
          end)

  @doc false
  @spec get(LocalizePad.Locales.locale(), :days | :months) ::
          %{optional(String.t()) => pos_integer()}
  def get(locale, kind) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@names, {id, kind}, %{})
      {:error, _reason} -> %{}
    end
  end
end
