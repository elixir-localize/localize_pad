defmodule LocalizePad.Lexicon.Tables do
  @moduledoc false

  # The deictic and recurrence tables of every language the lexicon has words
  # for, built when this module compiles.
  #
  # The words come from `priv/reckon/words.exs`, which is committed, and not
  # from CLDR: see `LocalizePad.Lexicon.Words`. So nothing has to be started,
  # downloaded or configured for the tables to be right.

  alias LocalizePad.Lexicon

  @path Path.join([:code.priv_dir(:localize_pad), "reckon", "words.exs"])
  @external_resource @path

  {words, _binding} = Code.eval_file(@path)

  # A language that has just been added to the lexicon is not in the file yet,
  # and reads as English until `mix reckon.generate_words` puts it there. That
  # task has to compile this module first, so it is a test that refuses the
  # difference and not the compiler.
  words = Map.take(words, Lexicon.known_locales())

  @deictics Map.new(words, fn {language, words} -> {language, words.deictics} end)

  @recurrence Map.new(words, fn {language, words} ->
                {language, Lexicon.build_recurrence(language, words)}
              end)

  @doc false
  @spec deictics(atom()) :: map()
  def deictics(language) do
    Map.get(@deictics, language, @deictics.en)
  end

  @doc false
  @spec recurrence(atom()) :: map()
  def recurrence(language) do
    Map.get(@recurrence, language, @recurrence.en)
  end
end
