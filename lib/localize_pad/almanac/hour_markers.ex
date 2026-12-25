defmodule LocalizePad.Almanac.HourMarkers do
  @moduledoc """
  The word a language writes after an hour to make it a time of day.

  German writes `18 Uhr` and Japanese `18時`. English and Spanish have no such
  word, since they write `6 PM` and `18:00`. French has one, the `h` of
  `18 h`, which CLDR does not give.

  The words are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for.

  ## Where the words come from

  CLDR has no list of them, but writes each in its patterns for an hour with no
  minutes: `h 'Uhr' B` in German and `BK時` in Japanese. What those patterns
  hold besides the hour and the time of day is the word. A pattern with minutes
  in it has a separator there instead, so those are not read.

  """

  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Names, Table}
  alias LocalizePad.Locales

  @doc """
  The words a language writes after an hour.

  ### Arguments

  * `locale` is a locale identifier or a `t:Localize.LanguageTag.t/0`. The
    default is `:en`.

  ### Returns

  * A list of words, which is empty for a language that has none.

  ### Examples

      iex> LocalizePad.Almanac.HourMarkers.words(:de)
      ["Uhr"]

      iex> LocalizePad.Almanac.HourMarkers.words(:en)
      []

  """
  @spec words(Locales.locale()) :: [String.t()]
  def words(locale \\ :en) do
    locale_id = Names.locale_id(locale)
    :ok = Table.ensure(__MODULE__, locale_id)
    {:ok, words} = Table.lookup(__MODULE__, locale_id, :words)

    words
  end

  @doc false
  @impl Table
  def rows(locale_id) do
    words =
      for {skeleton, pattern} <- patterns(locale_id),
          hour_only?(skeleton, pattern),
          word <- literals(pattern),
          uniq: true do
        word
      end

    [{:words, words}]
  end

  defp patterns(locale_id) do
    path = [:dates, :calendars, :gregorian, :available_formats]

    case Localize.Locale.get(locale_id, path) do
      {:ok, patterns} when is_map(patterns) -> patterns
      _no_patterns -> %{}
    end
  end

  # A few skeletons have a pattern for each plural form rather than one.
  defp hour_only?(skeleton, pattern) do
    skeleton = Atom.to_string(skeleton)

    is_binary(pattern) and skeleton =~ ~r/[hHKk]/ and not (skeleton =~ ~r/m/)
  end

  # The words of a pattern that are not fields of it. CLDR quotes one written
  # in letters, `'Uhr'`, and leaves any other as it is, `時`.
  #
  # A single Latin letter is not taken for a word, since it would be found
  # inside any word that holds it.
  defp literals(pattern) do
    ~r/'([^']+)'|([^a-zA-Z']+)/u
    |> Regex.scan(pattern)
    |> Enum.map(&List.last/1)
    |> Enum.flat_map(&String.split(&1, ~r/[\s\p{P}]+/u, trim: true))
    |> Enum.reject(&(&1 =~ ~r/^[a-zA-Z]$/))
  end
end
