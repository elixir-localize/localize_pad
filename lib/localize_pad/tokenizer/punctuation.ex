defmodule LocalizePad.Tokenizer.Punctuation do
  @moduledoc false

  # Reads the brackets and commas people put beside a time.
  #
  # `6pm (Sydney)` and `6pm, Sydney` are `6pm Sydney`. A comma between two
  # ranges, `9:00-12:00, 13:00-17:00`, lists them, and their lengths are added.
  # A comma with nothing but words after it, `at 5pm, call Bob`, is prose.
  #
  # Any other comma is left where it is, and the line has no answer.

  alias LocalizePad.Token

  @commas ["、", "，", "；"]

  @doc false
  @spec join([Token.t()]) :: [Token.t()]
  def join(tokens) do
    join(tokens, [])
  end

  # The tokens already read are kept in reverse, so the one before is first.
  defp join([], read) do
    Enum.reverse(read)
  end

  defp join(
         [
           %Token{kind: :operator, value: :lparen},
           %Token{kind: :zone} = zone,
           %Token{kind: :operator, value: :rparen} | rest
         ],
         [%Token{kind: :temporal} | _earlier] = read
       ) do
    join(rest, [zone | read])
  end

  defp join([token | rest], read) do
    if comma?(token) and time?(read) do
      join(rest, listed(token, rest, read) ++ read)
    else
      join(rest, [token | read])
    end
  end

  # What stands in place of the comma.
  defp listed(comma, rest, read) do
    cond do
      range?(rest) and ends_a_range?(read) -> [%{comma | kind: :operator, value: :list}]
      match?([%Token{kind: :zone} | _rest], rest) -> []
      Enum.all?(rest, &(&1.kind == :word)) -> []
      true -> [comma]
    end
  end

  defp comma?(%Token{kind: :operator, value: value}) do
    value in [:comma, :semicolon]
  end

  defp comma?(%Token{kind: :word, source: source}) do
    source in @commas
  end

  defp comma?(_token) do
    false
  end

  defp time?([%Token{kind: :zone}, %Token{kind: :temporal} | _earlier]) do
    true
  end

  defp time?([%Token{kind: :temporal} | _earlier]) do
    true
  end

  defp time?(_read) do
    false
  end

  defp ends_a_range?([%Token{kind: :zone} | read]) do
    ends_a_range?(read)
  end

  defp ends_a_range?([to, between, from | _earlier]) do
    range?([from, between, to])
  end

  defp ends_a_range?(_read) do
    false
  end

  defp range?([
         %Token{kind: :temporal, value: %{hour: _from}},
         %Token{value: between},
         %Token{kind: :temporal, value: %{hour: _to}} | _rest
       ]) do
    between in [:to, :minus]
  end

  defp range?(_tokens) do
    false
  end
end
