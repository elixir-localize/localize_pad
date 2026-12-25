defmodule LocalizePad.Almanac.Names do
  @moduledoc """
  The lookup every dataset of names shares.

  A dataset is a module that implements this behaviour and
  `LocalizePad.Almanac.Table`. It answers `c:resolve/2` with what a name means
  and `c:maximum_length/1` with how long a name can be, and its moduledoc says
  where the names come from.

  It lists its names in layers, the reader's own language first, and `rows/1`
  turns them into rows for the table. `resolve/3` reads them back: the name as
  it is spelled, and only when no layer has that, the name with its accents
  folded away.

  So a name that matches exactly can never be answered instead by a near-miss
  on somebody else's accents, and a reader who types `Bogota` for `Bogotá` or
  `Zurich` for `Zürich` is not making a mistake.

  ## Whether English is read too

  `LocalizePad.Almanac.Zones`, `LocalizePad.Almanac.Cities` and
  `LocalizePad.Almanac.Calendars` read English names in every locale, because
  those are the names other software prints and people paste. Currencies, units,
  months and days of the week are read in the reader's own language alone. Their
  English names are short and common enough to be other words: a French `mon` is
  `my`, and not Monday.

  """

  alias LocalizePad.Almanac.{Locales, Table}
  alias LocalizePad.Name

  @typedoc "Values by name, each name as `LocalizePad.Name.normalize/1` leaves it."
  @type layer :: %{optional(String.t()) => value :: term()}

  @doc """
  What a name means, or `:error` when the dataset has no such name.

  Anything that is not a name is not in the dataset either, so `nil`, text that
  is not valid UTF-8 and a locale nobody has heard of are answered and never
  raise.

  """
  @callback resolve(name :: String.t(), Locales.locale()) :: {:ok, value :: term()} | :error

  @doc """
  The length of the longest name the dataset has in a locale, in characters.

  """
  @callback maximum_length(Locales.locale()) :: non_neg_integer()

  @doc """
  The rows for some layers of names.

  ### Arguments

  * `layers` is a list of maps from a normalised name to its value. A name in
    two of them means what the earlier one says.

  ### Returns

  * A list of rows, for a dataset to answer `c:LocalizePad.Almanac.Table.rows/1`
    with.

  """
  @spec rows([layer()]) :: [{{:exact | :folded, String.t()} | :maximum_length, term()}]
  def rows(layers) when is_list(layers) do
    names = keyed(:exact, layers) ++ keyed(:folded, Enum.map(layers, &Name.folded_index/1))

    [{:maximum_length, longest(names)} | names]
  end

  @doc """
  The layers for the names of a calendar's days or months.

  ### Arguments

  * `names` is what `Localize.Calendar.days/1` or `Localize.Calendar.months/1`
    answers.

  ### Returns

  * Two layers, for `rows/1`: the names as CLDR has them, in full and
    abbreviated, and then each with an `s`. Both are empty when there are none.

  """
  @spec calendar_layers({:ok, map()} | {:error, term()}) :: [layer()]
  def calendar_layers({:ok, %{format: format}}) do
    written =
      for width <- [:abbreviated, :wide],
          {number, name} <- Map.get(format, width, %{}),
          into: %{} do
        {Name.normalize(name), number}
      end

    [written, Map.new(written, fn {name, number} -> {name <> "s", number} end)]
  end

  def calendar_layers(_no_names) do
    [%{}, %{}]
  end

  @doc """
  Resolves a name in a dataset.

  ### Arguments

  * `dataset` is a module whose rows come from `rows/1`.

  * `name` is a name as somebody typed it.

  * `locale` is the locale the name is written in.

  ### Returns

  * `{:ok, value}`, or

  * `:error` when the dataset has no such name, or `name` is not a string.

  """
  @spec resolve(Table.dataset(), String.t(), Locales.locale()) :: {:ok, term()} | :error
  def resolve(dataset, name, locale) when is_binary(name) do
    locale_id = Locales.id(locale)
    :ok = Table.ensure(dataset, locale_id)

    case Table.lookup(dataset, locale_id, {:exact, Name.normalize(name)}) do
      {:ok, value} -> {:ok, value}
      :error -> Table.lookup(dataset, locale_id, {:folded, Name.fold(name)})
    end
  end

  def resolve(_dataset, _not_a_name, _locale) do
    :error
  end

  @doc """
  The length of the longest name a dataset has in a locale, in characters.

  Words are gathered up to this length and no further, which is what bounds the
  search for a name written in several of them. Counting words instead cannot
  work: a name holds commas, parentheses, hyphens and a katakana middle dot,
  and how many tokens those become is the tokenizer's business.

  ### Arguments

  * `dataset` is a module whose rows come from `rows/1`.

  * `locale` is the locale the name is written in.

  ### Returns

  * An integer, which is 0 when the dataset has no names in that locale.

  """
  @spec maximum_length(Table.dataset(), Locales.locale()) :: non_neg_integer()
  def maximum_length(dataset, locale) do
    {:ok, length} = Table.fetch(dataset, locale, :maximum_length)

    length
  end

  # The folded names count too, because folding can lengthen one: `ß` is `ss`.
  defp longest(names) do
    names
    |> Enum.map(fn {{_kind, name}, _value} -> String.length(name) end)
    |> Enum.max(fn -> 0 end)
  end

  defp keyed(kind, layers) do
    names = Enum.reduce(layers, %{}, fn layer, names -> Map.merge(layer, names) end)

    for {name, value} <- names do
      {{kind, name}, value}
    end
  end
end
