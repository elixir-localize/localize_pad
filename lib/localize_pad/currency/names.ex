defmodule LocalizePad.Currency.Names do
  @moduledoc false

  # Currency name to code for every locale a reader can ask in, built when
  # this module compiles.
  #
  # It was built on first use and kept in `:persistent_term`. Every write
  # there is a system-wide garbage collection, and a lazy cache does one per
  # locale while the node is serving requests. These are CLDR's names for
  # currencies, not their rates — `Australian dollar` is what it was last
  # year — so the table belongs in the module.
  #
  # `LocalizePad.Currency.build_names/1` stays where it is rather than moving
  # here: which currencies are tender and which plural forms count is about
  # currencies, and belongs beside the module that documents them. This module
  # compiles after `Currency`, which depends on it only at run time, so there
  # is no cycle.

  alias LocalizePad.Currency
  alias LocalizePad.Name

  @locales LocalizePad.Locales.Baked.locales()

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before any of it can be read — and at compile time
  # nothing has started it.
  {:ok, _started} = Application.ensure_all_started(:localize)

  @names (for locale <- @locales, into: %{} do
            # Keyed by the same matched id `get/1` looks up, so a caller's
            # atom, string or language tag cannot miss a locale that is here.
            {:ok, id} = Localize.Locale.cldr_locale_id_from(locale)

            {id, Currency.build_names(locale)}
          end)

  # The same names with their accents folded away, read only after the exact
  # name has missed.
  @folded (for {id, names} <- @names, into: %{} do
             {id, Name.folded_index(names)}
           end)

  @doc false
  @spec get(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def get(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@names, id, %{})
      {:error, _reason} -> %{}
    end
  end

  @doc false
  @spec folded(LocalizePad.Locales.locale()) :: %{optional(String.t()) => String.t()}
  def folded(locale) do
    case Localize.Locale.cldr_locale_id_from(locale) do
      {:ok, id} -> Map.get(@folded, id, %{})
      {:error, _reason} -> %{}
    end
  end
end
