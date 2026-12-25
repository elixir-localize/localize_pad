defmodule LocalizePad.Lexicon.Words do
  @moduledoc """
  The words of the calculation language that CLDR supplies.

  `today` and `next month`, the spelled numbers and positions in `every two
  weeks` and `the second Monday`, and the words for a day of the week. The
  rest of the vocabulary is written by hand in `LocalizePad.Lexicon`, which
  joins the two.

  ## Why they are kept in a file

  They are read from CLDR by `mix reckon.generate_words`, written to
  `priv/reckon/words.exs`, and compiled from there. Reading CLDR as the
  lexicon compiles would make the words depend on the project it is compiled
  in: where Localize has no German data it answers with English, so German
  would be compiled as `yesterday` and `today` with no error to say so.

  The languages are the ones `LocalizePad.Lexicon` has words for, and no
  others, so the file is the same whatever `:supported_locales` holds.

  """

  alias Localize.Locale.Provider
  alias LocalizePad.Name

  # A week is absent for the reason given in `LocalizePad.Temporal`: the week
  # a reader means begins on the day their own locale begins it, which is not
  # the ISO week a `Tempo` holds. An hour and a minute are absent because
  # CLDR names only their offset 0 and names it as a span rather than a
  # moment — Japanese writes `1 時間以内`, "within 1 hour".
  @relative_periods [:month, :year, :quarter]

  @relative_offsets [-1, 0, 1]

  # How far apart a recurrence can be spelled: `every two weeks`.
  @intervals 2..12

  # Every day a month has. Each consumer bounds this for itself and none wants
  # the same range, so this is the widest: the tokenizer takes 1 to 31 for a
  # day of the month, `Recurrence` refuses a weekday position outside -5..5,
  # and the lexicon keeps 2 to 12 as intervals.
  @spelled_ordinals 1..31

  @heading """
  # The words of the calculation language that CLDR supplies. Written by
  # `mix reckon.generate_words` and compiled into `LocalizePad.Lexicon`.
  # Derived from the Unicode CLDR, under the Unicode License v3.
  """

  @typedoc "The words of one language."
  @type t :: %{
          deictics: %{LocalizePad.Lexicon.deictic() => [String.t()]},
          cardinals: %{String.t() => pos_integer()},
          ordinals: %{String.t() => pos_integer()},
          day_of_week: [[String.t()]]
        }

  @doc """
  Reads the words of a language from CLDR.

  ### Arguments

  * `language` is a language code such as `:de`.

  ### Returns

  * `{:ok, words}`, or

  * `{:error, {:no_locale_data, language}}` when Localize does not have the
    language's own data and would answer with another's.

  ### Example

      iex> {:ok, words} = LocalizePad.Lexicon.Words.read(:de)
      iex> {words.deictics.tomorrow, words.ordinals["zweiten"], words.cardinals["zwei"]}
      {["morgen"], 2, 2}

  """
  @spec read(atom()) :: {:ok, t()} | {:error, {:no_locale_data, atom()}}
  def read(language) when is_atom(language) do
    case Provider.load_with_fallback(Provider.PersistentTerm, language) do
      {:ok, _data, ^language} ->
        {:ok,
         %{
           deictics: deictics(language),
           cardinals: cardinals(language),
           ordinals: ordinals(language),
           day_of_week: day_of_week(language)
         }}

      _another_language ->
        {:error, {:no_locale_data, language}}
    end
  end

  @doc """
  Writes the words of several languages as the text of `priv/reckon/words.exs`.

  ### Arguments

  * `languages` is a map of language to words, as `read/1` returns them.

  ### Returns

  * Elixir source that evaluates to `languages`. The same words always give the
    same text.

  """
  @spec render(%{atom() => t()}) :: String.t()
  def render(languages) when is_map(languages) do
    source =
      languages
      |> inspect(limit: :infinity, printable_limit: :infinity, custom_options: [sort_maps: true])
      |> Code.format_string!()

    IO.iodata_to_binary([@heading, source, "\n"])
  end

  # `today`, `tomorrow` and `yesterday` are CLDR's relative day names, and
  # `now` is the relative *second*. German also has `vorgestern` and
  # `übermorgen`, which are read as the days they name.
  defp deictics(language) do
    day = relative(language, :day)
    second = relative(language, :second)

    named = %{
      now: forms(second[0]),
      today: forms(day[0]),
      tomorrow: forms(day[1]),
      yesterday: forms(day[-1]),
      day_after_tomorrow: forms(day[2]),
      day_before_yesterday: forms(day[-2])
    }

    Map.merge(named, period_deictics(language))
  end

  # `this month`, `next year`, `letztes Quartal`, `le mois dernier`, 今月, from
  # the same `date_fields` as the day names above. A day keeps the names it has
  # because a language gives it names rather than a pattern: `yesterday` is not
  # `last day`, and German has `vorgestern` where it has no word for the month
  # before last.
  defp period_deictics(language) do
    for period <- @relative_periods,
        relatives = relative(language, period),
        offset <- @relative_offsets,
        into: %{} do
      {{period, offset}, forms(relatives[offset])}
    end
  end

  defp relative(language, field) do
    case Localize.Locale.get(language, [:date_fields, field, :standard, :relative_ordinal]) do
      {:ok, relatives} when is_map(relatives) -> relatives
      _absent -> %{}
    end
  end

  defp forms(nil) do
    []
  end

  defp forms(word) when is_binary(word) do
    [String.downcase(word)]
  end

  # How the language says a number (`two`, `zwei`, `deux`, `dos`), for `alle
  # zwei Wochen`.
  defp cardinals(language) do
    for count <- @intervals,
        {:ok, spelled} <-
          [Localize.Number.to_string(count, locale: language, format: :spellout_cardinal)],
        into: %{} do
      {String.downcase(spelled), count}
    end
  end

  # How the language says a position. The inflections come with it: German has
  # `spellout_ordinal` and four more rule sets for its cases, French has
  # masculine, feminine and their plurals, and Spanish has no plain set at all.
  #
  # `Name.normalize/1` rather than `String.downcase/1`, because CLDR spells a
  # German compound with soft hyphens in it — 21 is
  # `ein\u00ADund\u00ADzwanzigster` — and a word carrying those is one no
  # reader can type.
  defp ordinals(language) do
    for position <- @spelled_ordinals,
        format <- ordinal_formats(language),
        {:ok, spelled} <- [Localize.Number.to_string(position, locale: language, format: format)],
        into: %{} do
      {Name.normalize(spelled), position}
    end
  end

  defp ordinal_formats(language) do
    case Localize.Locale.get(language, [:rbnf]) do
      {:ok, rbnf} ->
        rbnf
        |> Map.values()
        |> Enum.flat_map(&Map.keys/1)
        |> Enum.filter(&String.starts_with?(to_string(&1), "spellout_ordinal"))

      _absent ->
        []
    end
  end

  # CLDR's own field name for the concept: "Wochentag", "jour de la semaine",
  # "曜日". It is written as a phrase — "day of the week" — and the matcher
  # wants the words that carry it. Short words are dropped because `of` and
  # `the` are in every English sentence and would match anything.
  defp day_of_week(language) do
    case Localize.Locale.get(language, [:date_fields, :weekday, :standard, :display_name]) do
      {:ok, name} ->
        name
        |> String.downcase()
        |> String.split(~r/\s+/u, trim: true)
        |> Enum.filter(&(String.length(&1) > 2))
        |> phrases()

      _absent ->
        []
    end
  end

  defp phrases([]) do
    []
  end

  defp phrases(words) do
    [words]
  end
end
