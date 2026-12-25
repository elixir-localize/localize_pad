defmodule Mix.Tasks.Reckon.GenerateWords do
  @shortdoc "Writes the words of the calculation language that CLDR supplies"

  @moduledoc """
  Reads the words of the calculation language that CLDR supplies, for every
  language in `LocalizePad.Lexicon`, and writes them to
  `priv/reckon/words.exs`.

      mix reckon.generate_words

  Run it after adding a language to the lexicon, and when a new release of
  Localize brings a new CLDR: a test fails when the file is not what CLDR has.

  Each language must be in `:supported_locales`. Nothing is written when the
  data of one of them is missing.

  """

  use Mix.Task

  alias LocalizePad.Lexicon
  alias LocalizePad.Lexicon.Words

  @requirements ["app.config"]

  @path "priv/reckon/words.exs"

  @impl Mix.Task
  def run(_arguments) do
    Mix.Task.run("localize.download_locales")
    {:ok, _started} = Application.ensure_all_started(:localize)

    text =
      Lexicon.known_locales()
      |> Map.new(&{&1, read!(&1)})
      |> Words.render()

    File.mkdir_p!(Path.dirname(@path))
    File.write!(@path, text)

    Mix.shell().info(
      "Wrote the words of #{length(Lexicon.known_locales())} languages to #{@path}"
    )
  end

  defp read!(language) do
    case Words.read(language) do
      {:ok, words} ->
        words

      {:error, {:no_locale_data, language}} ->
        Mix.raise("There is no CLDR data for #{language}. Is it in :supported_locales?")
    end
  end
end
