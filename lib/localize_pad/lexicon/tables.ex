defmodule LocalizePad.Lexicon.Tables do
  @moduledoc false

  # The deictic and recurrence tables for every supported locale, built when
  # this module compiles.
  #
  # Both were built from CLDR on first use and kept in `:persistent_term`.
  # Every write there collects the whole node, and a lazy cache does one per
  # locale while requests are being served. Neither table changes for a given
  # CLDR version, so they are built here instead.
  #
  # `Lexicon.deictics/1` and `Lexicon.recurrence/1` are public and take any
  # locale, so a locale outside `:supported_locales` is not baked and is built
  # on the spot by the caller — uncached, as it was before the cache existed,
  # and without a write. The locale of a sheet is validated against that set,
  # so the built path is not reached in this application.

  alias LocalizePad.Lexicon

  # Every locale `Localize.Locale.cldr_locale_id_from/1` can answer with, which
  # is wider than the configured `:supported_locales`. See
  # `LocalizePad.Locales.Baked`.
  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read, and at compile time
  # nothing has started it.
  {:ok, _started} = Application.ensure_all_started(:localize)

  @deictics (for locale <- @locales, into: %{} do
               {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

               {id, Lexicon.build_deictics(locale)}
             end)

  @recurrence (for locale <- @locales, into: %{} do
                 {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

                 {id, Lexicon.build_recurrence(locale)}
               end)

  @doc false
  @spec deictics(atom()) :: map() | nil
  def deictics(id) do
    Map.get(@deictics, id)
  end

  @doc false
  @spec recurrence(atom()) :: map() | nil
  def recurrence(id) do
    Map.get(@recurrence, id)
  end
end
