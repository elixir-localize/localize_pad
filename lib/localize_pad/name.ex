defmodule LocalizePad.Name do
  @moduledoc false

  # How a name a reader types is matched against a name CLDR wrote.
  #
  # Every table that is keyed by a name and every lookup into one goes through
  # here, so that a key and the name looked up cannot disagree — which is how
  # `Reykjavík` came to work in the almanac and not in the zone table.
  #
  # `normalize/1` is what a name is stored and looked up as. `fold/1` is the
  # second chance, tried only after the exact name has missed, so no name that
  # matched before can stop matching.

  @doc false
  @spec normalize(String.t()) :: String.t()
  def normalize(name) do
    name
    |> drop_format_characters()
    |> String.trim()
    |> String.downcase()
  end

  # Every word of every line is offered to the zone table, so this is a hot
  # path and an ASCII name takes the short way: no code point below U+0080 is
  # a format character, so there is nothing to drop. Text that is not valid
  # UTF-8 takes it too, because a Unicode pattern raises on it rather than
  # failing — and a line pasted from somewhere with another encoding reaches
  # here like any other.
  defp drop_format_characters(name) do
    if ascii?(name) or not String.valid?(name) do
      name
    else
      # CLDR's names carry typesetting hints a reader never types: the German
      # exemplar city for `Atlantic/Reykjavik` is `Reykja­vík`, with a soft
      # hyphen where the word may break.
      String.replace(name, ~r/\p{Cf}/u, "")
    end
  end

  @doc false
  @spec fold(String.t()) :: String.t()
  def fold(name) do
    normalized = normalize(name)

    # Most names reaching here are ASCII — every word of an English line is
    # offered to the zone table — and an ASCII name folds to itself, so the
    # work below is skipped rather than done and thrown away.
    if ascii?(normalized) do
      normalized
    else
      unaccented(normalized)
    end
  end

  # `characters_to_nfd_binary/1` answers an error tuple rather than a binary
  # when the name is not valid UTF-8, and a tuple handed to `String.graphemes/1`
  # raises. Every word of every line reaches here, and some of them are pasted
  # from somewhere with a different encoding, so a name that is not text is
  # returned as it came: there are no accents to fold off it, and the exact
  # lookup remains the only one that can match it.
  defp unaccented(normalized) do
    case :unicode.characters_to_nfd_binary(normalized) do
      decomposed when is_binary(decomposed) -> recomposed(decomposed)
      _not_text -> normalized
    end
  end

  defp recomposed(decomposed) do
    folded = decomposed |> String.graphemes() |> Enum.map_join(&unaccent/1)

    case :unicode.characters_to_nfc_binary(folded) do
      composed when is_binary(composed) -> composed
      _not_text -> folded
    end
  end

  @doc false
  @spec folded_index(%{optional(String.t()) => value}) :: %{optional(String.t()) => value}
        when value: term()
  def folded_index(table) do
    # Built from a table of exact names, and read only after the exact name
    # has missed. No two names in any table fold to one today; if ever two do,
    # the first by name wins and both exact spellings still reach their own.
    table
    |> Enum.sort()
    |> Enum.reduce(%{}, fn {name, value}, index ->
      Map.put_new(index, fold(name), value)
    end)
  end

  defp ascii?(name) do
    byte_size(name) == String.length(name)
  end

  # A mark is dropped only where it sits on a Latin letter. Japanese writes a
  # voiced consonant as a kana and a combining mark — `ダ` is `タ` and U+3099 —
  # so dropping marks everywhere turns `アムステルダム` into `アムステルタム`,
  # which is a different word, and `ジャカルタ` into `シャカルタ`. In NFD a
  # grapheme is a base and the marks belonging to it, so the grapheme's first
  # character is the base to test.
  defp unaccent(grapheme) do
    if Regex.match?(~r/^\p{Latin}/u, grapheme) do
      String.replace(grapheme, ~r/\p{Mn}/u, "")
    else
      grapheme
    end
  end
end
