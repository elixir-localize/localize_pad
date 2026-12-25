defmodule LocalizePad.Name do
  @moduledoc false

  # How a name a reader types is matched against a name CLDR wrote.
  #
  # Every table that is keyed by a name and every lookup into one goes through
  # here, so that a key and the name looked up cannot disagree — which is how
  # `Reykjavík` came to work in a line about the sky and not in the zone table.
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

    # CLDR's `Latin-ASCII` is the identity on every printable ASCII character,
    # so a name that is already ASCII — nearly every word of an English line,
    # and this runs on each of them — skips the transform rather than paying
    # for a result equal to its input. The transform also raises rather than
    # failing on bytes that are not text, which `normalize/1` passes through.
    if ascii?(normalized) or not String.valid?(normalized) do
      normalized
    else
      transformed(normalized)
    end
  end

  # CLDR's own rule for writing a Latin name in ASCII, rather than the recipe
  # everybody reaches for. `NFD; [:Nonspacing Mark:] Remove; NFC` removes a
  # mark wherever it sits, and dakuten, handakuten, Devanagari nukta, Arabic
  # shadda and Hebrew dagesh are all nonspacing marks — so `アムステルダム`
  # becomes a word that is not Amsterdam. `Latin-ASCII` touches Latin alone,
  # and it also folds the letters a decomposition cannot reach: `ł`, `ø`, `ß`,
  # `æ`, and the curly apostrophe CLDR writes in 26 of our city names.
  #
  # `Unicode.Transform.transform/2` resolves the transform by name on each
  # call, which costs about 6 µs against 1 µs for the generated module behind
  # it. The ASCII test above keeps it off the hot path, so the supported API is
  # worth the difference.
  defp transformed(normalized) do
    case Unicode.Transform.transform(normalized, from: :latin, to: :ascii) do
      {:ok, folded} -> folded
      {:error, _reason} -> normalized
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
end
