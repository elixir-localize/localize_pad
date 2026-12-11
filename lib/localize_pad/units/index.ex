defmodule LocalizePad.Units.Index do
  @moduledoc false

  # The unit name-to-identifier index for every locale a reader can ask in,
  # built when this module compiles.
  #
  # It was built on first use and kept in `:persistent_term`. Every write
  # there is a system-wide garbage collection, and a lazy cache does one per
  # locale while the node is serving requests. The index is a function of
  # CLDR's unit display names and Unity's aliases, neither of which changes at
  # run time, so it belongs in the module.
  #
  # `LocalizePad.Units.build/1` stays where it is rather than moving here: the
  # German dative rule and the shortest-identifier-wins ordering are about
  # units, and belong beside the module that documents them. This module
  # compiles after `Units`, which depends on it only at run time, so there is
  # no cycle.

  alias LocalizePad.Units

  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read — and at compile time
  # nothing has started it.
  {:ok, _started} = Application.ensure_all_started(:localize)

  @index (for locale <- @locales, into: %{} do
            # Keyed by the same matched id `get/1` looks up, so a caller's
            # atom, string or language tag cannot miss a locale that is here.
            {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

            {id, Units.build(locale)}
          end)

  @doc false
  @spec get(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def get(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@index, id, %{})
      {:error, _reason} -> %{}
    end
  end
end
