defmodule LocalizePad.Text do
  @moduledoc false
  # What a sheet's text has to be before anything reads it.
  #
  # Everything downstream — the line classifier, the tokenizer, the name
  # tables, the highlighter — works with Unicode patterns and Unicode-aware
  # string functions, and those raise on bytes that are not valid UTF-8 rather
  # than failing. Guarding each one is not possible to do completely, so the
  # invariant is established once here instead: text that reaches a public
  # entry point is scrubbed, and everything after it is valid UTF-8.

  # The character Unicode reserves for a byte that cannot be represented, and
  # what a browser or an editor shows in the same situation.
  @replacement "�"

  @doc false
  @spec scrub(String.t()) :: String.t()
  def scrub(text) when is_binary(text) do
    # Nearly every line is already valid, so the common case is one scan and
    # the original binary back — not a copy.
    if String.valid?(text) do
      text
    else
      text |> scrubbed() |> IO.iodata_to_binary()
    end
  end

  # One replacement character per bad byte, rather than one per maximal
  # ill-formed subsequence as the Unicode recommendation has it. The text is
  # already damaged and this only governs how it looks; what matters is that
  # the result is text.
  defp scrubbed(text) do
    case :unicode.characters_to_binary(text) do
      valid when is_binary(valid) -> valid
      {:error, valid, <<_byte, rest::binary>>} -> [valid, @replacement, scrubbed(rest)]
      {:error, valid, <<>>} -> [valid, @replacement]
      {:incomplete, valid, _rest} -> [valid, @replacement]
    end
  end
end
