defmodule LocalizePad.Almanac.Calendars do
  @moduledoc """
  The names people write for a calendar, and the calendar module each means.

  A name is read in the reader's own language and in English, with the word for
  calendar or without it: `Hebrew calendar` and `Hebrew`, `calendrier
  hébraïque` and `hébraïque`. German's adjectives are read in every case, since
  a date is `im jüdischen Kalender`.

  The two forms are told apart, because they do not carry the same weight.
  `Japanese calendar` can only be a calendar, where `Japanese` is a word for a
  great many things.

  The names are kept in `LocalizePad.Almanac.Table`, built for a locale the
  first time it is asked for.

  ## Where the names come from

  Most are CLDR's, read through Localize. The rest are written here, and are of
  two kinds: calendars CLDR does not name, such as the Julian and the
  Vietnamese, and other words for one it does, such as `hebräisch` beside
  CLDR's `jüdisch`.

  ## Which Islamic calendar

  There are five, which differ by a day or so. `Islamic` and `Hijri` on their
  own mean Umm al-Qura, the civil calendar of Saudi Arabia. The two tabular ones
  and the Saudi sighting one are read by the whole name CLDR gives them, in the
  languages it names them in. The observational one has no name of its own.

  """

  @behaviour LocalizePad.Almanac.Names
  @behaviour LocalizePad.Almanac.Table

  alias LocalizePad.Almanac.{Locales, Names, Table}
  alias LocalizePad.Name

  # By the key CLDR files the name under. ISO 8601 is left out: it is a way of
  # numbering weeks rather than another name for a date.
  @calendars %{
    buddhist: Calendrical.Buddhist,
    chinese: Calendrical.Chinese,
    coptic: Calendrical.Coptic,
    dangi: Calendrical.Korean,
    ethiopic: Calendrical.Ethiopic,
    ethiopic_amete_alem: Calendrical.Ethiopic.AmeteAlem,
    gregorian: Calendar.ISO,
    hebrew: Calendrical.Hebrew,
    indian: Calendrical.Indian,
    islamic: Calendrical.Islamic.UmmAlQura,
    islamic_civil: Calendrical.Islamic.Civil,
    islamic_rgsa: Calendrical.Islamic.Rgsa,
    islamic_tbla: Calendrical.Islamic.Tbla,
    islamic_umalqura: Calendrical.Islamic.UmmAlQura,
    japanese: Calendrical.Japanese,
    persian: Calendrical.Persian,
    roc: Calendrical.Roc
  }

  # Names CLDR does not have, written as CLDR would write them so that both are
  # read in the same forms.
  @other_names %{
    en: %{
      "Bangla Calendar" => Calendrical.Bangla,
      "Bengali Calendar" => Calendrical.Bangla,
      "Ethiopian Calendar" => Calendrical.Ethiopic,
      "Indian Calendar" => Calendrical.Indian,
      "Islamic Calendar" => Calendrical.Islamic.UmmAlQura,
      "Jalali Calendar" => Calendrical.Persian,
      "Jewish Calendar" => Calendrical.Hebrew,
      "Julian Calendar" => Calendrical.Julian,
      "Korean Calendar" => Calendrical.Korean,
      "Muslim Calendar" => Calendrical.Islamic.UmmAlQura,
      "ROC Calendar" => Calendrical.Roc,
      "Umm al-Qura Calendar" => Calendrical.Islamic.UmmAlQura,
      "Vietnamese Calendar" => Calendrical.Vietnamese
    },
    de: %{
      "Bengalischer Kalender" => Calendrical.Bangla,
      "Hebräischer Kalender" => Calendrical.Hebrew,
      "Indischer Kalender" => Calendrical.Indian,
      "Islamischer Kalender" => Calendrical.Islamic.UmmAlQura,
      "Julianischer Kalender" => Calendrical.Julian,
      "Koreanischer Kalender" => Calendrical.Korean,
      "Vietnamesischer Kalender" => Calendrical.Vietnamese
    },
    fr: %{
      "calendrier bengali" => Calendrical.Bangla,
      "calendrier bouddhique" => Calendrical.Buddhist,
      "calendrier coréen" => Calendrical.Korean,
      "calendrier hébreu" => Calendrical.Hebrew,
      "calendrier islamique" => Calendrical.Islamic.UmmAlQura,
      "calendrier juif" => Calendrical.Hebrew,
      "calendrier julien" => Calendrical.Julian,
      "calendrier minguo" => Calendrical.Roc,
      "calendrier musulman" => Calendrical.Islamic.UmmAlQura,
      "calendrier vietnamien" => Calendrical.Vietnamese
    },
    es: %{
      "calendario bengalí" => Calendrical.Bangla,
      "calendario coreano" => Calendrical.Korean,
      "calendario indio" => Calendrical.Indian,
      "calendario islámico" => Calendrical.Islamic.UmmAlQura,
      "calendario judío" => Calendrical.Hebrew,
      "calendario juliano" => Calendrical.Julian,
      "calendario minguo" => Calendrical.Roc,
      "calendario musulmán" => Calendrical.Islamic.UmmAlQura,
      "calendario vietnamita" => Calendrical.Vietnamese
    },
    ja: %{
      "グレゴリオ暦" => Calendar.ISO,
      "ヒジュラ暦" => Calendrical.Islamic.UmmAlQura,
      "ベトナム暦" => Calendrical.Vietnamese,
      "ヘブライ暦" => Calendrical.Hebrew,
      "ユリウス暦" => Calendrical.Julian,
      "民国暦" => Calendrical.Roc,
      "西暦" => Calendar.ISO
    }
  }

  # What is left when a name loses the word for calendar. Japanese has none to
  # lose: `和暦` without its last character is only `Japan`.
  @calendar_word %{
    en: ~r/ calendar$/,
    de: ~r/[ -]kalender$/,
    fr: ~r/^calendrier /,
    es: ~r/^calendario (de la )?/
  }

  @german_endings ["er", "e", "en", "em", "es"]

  @typedoc "Whether a name has the word for calendar in it."
  @type form :: :full | :short

  @doc """
  Resolves the name of a calendar to its module.

  ### Arguments

  * `name` is the name of a calendar, in any case, with or without its accents.

  * `locale` is the locale the name is written in. English is read as well,
    whatever this is. The default is `:en`.

  ### Returns

  * `{:ok, {module, form}}` where `form` is `:full` when the name has the word
    for calendar in it and `:short` when it does not, or

  * `:error` when the name is not a calendar.

  ### Examples

      iex> LocalizePad.Almanac.Calendars.resolve("Hebrew")
      {:ok, {Calendrical.Hebrew, :short}}

      iex> LocalizePad.Almanac.Calendars.resolve("jüdischen Kalender", :de)
      {:ok, {Calendrical.Hebrew, :full}}

      iex> LocalizePad.Almanac.Calendars.resolve("breakfast")
      :error

  """
  @impl Names
  @spec resolve(String.t(), Locales.locale()) :: {:ok, {module(), form()}} | :error
  def resolve(name, locale \\ :en) do
    Names.resolve(__MODULE__, name, locale)
  end

  @doc """
  The length of the longest name a locale can match, in characters.

  ### Arguments

  * `locale` is the locale the name is written in. The default is `:en`.

  ### Returns

  * An integer.

  ### Example

      iex> LocalizePad.Almanac.Calendars.maximum_length() >= String.length("Hebrew Calendar")
      true

  """
  @impl Names
  @spec maximum_length(Locales.locale()) :: non_neg_integer()
  def maximum_length(locale \\ :en) do
    Names.maximum_length(__MODULE__, locale)
  end

  @doc false
  @impl Table
  def rows(locale_id) do
    locale_id
    |> own_and_english()
    |> Enum.map(&names/1)
    |> Names.rows()
  end

  defp own_and_english(locale_id) do
    Enum.uniq([locale_id, :en])
  end

  defp names(locale_id) do
    language = language(locale_id)
    other_names = Map.get(@other_names, language, %{})

    for {name, calendar} <- Map.to_list(other_names) ++ cldr_names(locale_id),
        {written, form} <- forms(Name.normalize(name), language),
        into: %{} do
      {written, {calendar, form}}
    end
  end

  defp language(locale_id) do
    case Localize.validate_locale(locale_id) do
      {:ok, language_tag} -> language_tag.language
      {:error, _reason} -> :en
    end
  end

  defp cldr_names(locale_id) do
    case Localize.Locale.get(locale_id, [:locale_display_names, :types]) do
      {:ok, %{calendar: names}} ->
        for {type, name} <- names, is_binary(name), calendar = @calendars[type] do
          {name, calendar}
        end

      _no_names ->
        []
    end
  end

  defp forms(name, :de) do
    case Regex.run(~r/^(.+isch)er (\S*kalender)$/u, name) do
      [_name, stem, noun] -> inflected(stem, noun)
      nil -> shortened(name, :de)
    end
  end

  defp forms(name, language) do
    shortened(name, language)
  end

  defp inflected(stem, noun) do
    full =
      for ending <- @german_endings, noun <- [noun, noun <> "s"] do
        {"#{stem}#{ending} #{noun}", :full}
      end

    if noun == "kalender" do
      full ++ for ending <- ["" | @german_endings], do: {stem <> ending, :short}
    else
      full
    end
  end

  defp shortened(name, language) do
    word = Map.get(@calendar_word, language)

    if is_nil(word) or not Regex.match?(word, name) do
      [{name, :full}]
    else
      [{name, :full}, {Regex.replace(word, name, ""), :short}]
    end
  end
end
