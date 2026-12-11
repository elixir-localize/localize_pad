defmodule LocalizePad.Locales.Baked do
  @moduledoc false

  # The locales every compile-time table is built for.
  #
  # `Localize.Locale.cldr_locale_id_from/1` does not merely normalise a locale,
  # it *matches* it: `:ru` and `:"zh-Hant"` both answer `:en`, `:"de-AT"`
  # answers `:de`, and a `%Localize.LanguageTag{}` answers its matched id. So
  # the ids it can return are exactly `Localize.supported_locales/0`, and a
  # table built for those covers every locale a caller can name.
  #
  # The configured `:supported_locales` alone does not cover them. Localize
  # adds `:und` to the set, and `:und` answers itself rather than resolving to
  # English — it has its own CLDR data, 319 unit names among it. A table keyed
  # from the configured list therefore missed it and read as empty, which is
  # the one locale where a baked table could be wrong rather than merely cold.
  #
  # The configured list is read through `compile_env/3` so that changing it
  # recompiles this module, and with it every table built from this list.

  @configured Application.compile_env(:localize, :supported_locales, [:en])

  # Localize keeps its locale data behind a loader process, so its application
  # has to be running before `supported_locales/0` can answer — and at compile
  # time nothing has started it. This is the start-order dependency rule: a
  # module that reaches a library's data while it compiles starts that library
  # itself.
  {:ok, _started} = Application.ensure_all_started(:localize)

  @locales Enum.uniq(@configured ++ Localize.supported_locales())

  @doc false
  @spec locales() :: [atom()]
  def locales do
    @locales
  end
end
