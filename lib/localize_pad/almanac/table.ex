defmodule LocalizePad.Almanac.Table do
  @moduledoc """
  Owns the ETS table that names a reader can type are looked up in.

  A dataset is a module that implements `c:rows/1`, and its rows for one
  locale are built the first time somebody asks for them. `fetch/3` reads one,
  building them first where it has to. `ensure/2` and `lookup/3` are its two
  halves, for a reader that wants several rows.

  ## Why one row per name

  A read copies the row out of the table into the process that asked. A
  locale's names kept as one map under one key would be copied whole for every
  word of every line, so each name is a row of its own and a lookup copies one
  value.

  ## Why a process

  An ETS table belongs to a process and goes when it does, so the owner is
  supervised. Builds go through it too: two readers who ask for German at the
  same moment wait for one build rather than doing it twice. Reads do not —
  they go straight to the table, from any process.

  The locale data itself comes from Localize, which may fetch it over the
  network the first time, so a build has no timeout. `:localize` must be
  started before anything is looked up; the application's dependencies see to
  that.

  """

  use GenServer

  alias LocalizePad.Almanac.Locales

  @table __MODULE__

  @typedoc "A module that implements this behaviour."
  @type dataset :: module()

  @typedoc "What a dataset files a value under, within one locale."
  @type key :: term()

  @doc """
  Every row a dataset has for one locale.

  Called in the process that owns the table, so it must return rather than
  raise: a raise takes the table, and every dataset in it, down with it.

  """
  @callback rows(locale_id :: atom()) :: [{key(), value :: term()}]

  @doc """
  Starts the process that owns the table.

  ### Arguments

  * `options` is a keyword list of options. There are none at present.

  ### Returns

  * `{:ok, pid}`, or

  * `{:error, {:already_started, pid}}` when the table already has an owner.

  """
  @spec start_link(Keyword.t()) :: GenServer.on_start()
  def start_link(options \\ []) do
    GenServer.start_link(__MODULE__, options, name: __MODULE__)
  end

  @doc """
  Reads one row, building the dataset's rows for the locale if need be.

  ### Arguments

  * `dataset` is a module that implements `LocalizePad.Almanac.Table`.

  * `locale` is a locale identifier or a `t:Localize.LanguageTag.t/0`.

  * `key` is what the dataset filed the value under.

  ### Returns

  * `{:ok, value}`, or

  * `:error` when the dataset has no such row.

  """
  @spec fetch(dataset(), Locales.locale(), key()) :: {:ok, term()} | :error
  def fetch(dataset, locale, key) do
    locale_id = Locales.id(locale)
    :ok = ensure(dataset, locale_id)

    lookup(dataset, locale_id, key)
  end

  @doc """
  Builds a dataset's rows for a locale, unless they are there already.

  ### Arguments

  * `dataset` is a module that implements `LocalizePad.Almanac.Table`.

  * `locale_id` is a CLDR locale id, as `LocalizePad.Almanac.Locales.id/1`
    answers it. Those are a closed set, which is what bounds the table.

  ### Returns

  * `:ok`.

  """
  @spec ensure(dataset(), atom()) :: :ok
  def ensure(dataset, locale_id) when is_atom(dataset) and is_atom(locale_id) do
    if built?(dataset, locale_id) do
      :ok
    else
      GenServer.call(__MODULE__, {:build, dataset, locale_id}, :infinity)
    end
  end

  @doc """
  Reads one row, which `ensure/2` must have built.

  ### Arguments

  * `dataset` is a module that implements `LocalizePad.Almanac.Table`.

  * `locale_id` is the CLDR locale id given to `ensure/2`.

  * `key` is what the dataset filed the value under.

  ### Returns

  * `{:ok, value}`, or

  * `:error` when the dataset has no such row.

  """
  @spec lookup(dataset(), atom(), key()) :: {:ok, term()} | :error
  def lookup(dataset, locale_id, key) do
    case :ets.lookup(@table, {dataset, locale_id, key}) do
      [{_key, value}] -> {:ok, value}
      [] -> :error
    end
  end

  @impl GenServer
  def init(_options) do
    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])

    {:ok, nil}
  end

  @impl GenServer
  def handle_call({:build, dataset, locale_id}, _from, state) do
    # Asked again here because another reader's build may have finished while
    # this one waited its turn.
    if not built?(dataset, locale_id) do
      build(dataset, locale_id)
    end

    {:reply, :ok, state}
  end

  # One insert for the rows and the mark that says they are there. ETS inserts
  # a list atomically, so no reader can find the mark without the rows.
  defp build(dataset, locale_id) do
    rows =
      for {key, value} <- dataset.rows(locale_id) do
        {{dataset, locale_id, key}, value}
      end

    :ets.insert(@table, [{{dataset, locale_id}, :built} | rows])
  end

  # Between the owner stopping and its supervisor starting another there is no
  # table, and asking a missing table for a member raises.
  defp built?(dataset, locale_id) do
    :ets.whereis(@table) != :undefined and :ets.member(@table, {dataset, locale_id})
  end
end
