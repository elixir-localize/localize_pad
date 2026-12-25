defmodule LocalizePad.Almanac.NamesTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.{Names, Table}

  defmodule Dataset do
    @behaviour Table

    # `cote` is an exact name in the last layer and a folded one in the first.
    @impl Table
    def rows(_locale_id) do
      Names.rows([
        %{"côte" => :coast, "shared" => :first},
        %{"shared" => :second, "cote" => :rating}
      ])
    end
  end

  test "a name in two layers means what the earlier one says" do
    assert Names.resolve(Dataset, "shared", :en) == {:ok, :first}
  end

  test "an exact name in any layer beats a folded one in an earlier layer" do
    assert Names.resolve(Dataset, "cote", :en) == {:ok, :rating}
    assert Names.resolve(Dataset, "côte", :en) == {:ok, :coast}
  end

  test "a name nobody wrote exactly is tried with its accents folded away" do
    assert Names.resolve(Dataset, "CÔTÉ", :en) == {:ok, :coast}
    assert Names.resolve(Dataset, "coast", :en) == :error
  end

  test "the longest name counts the folded ones, and nothing is 0" do
    defmodule Folded do
      @behaviour Table

      @impl Table
      def rows(:en) do
        Names.rows([%{"straße" => 1}])
      end

      def rows(_locale_id) do
        Names.rows([%{}])
      end
    end

    assert Names.maximum_length(Folded, :en) == String.length("strasse")
    assert Names.maximum_length(Folded, :de) == 0
  end

  # Found rather than listed, so that a dataset added later is held to this too.
  describe "every dataset of names" do
    @locales [:en, :"en-GB", :"en-AU", :de, :fr, :es, :ja]

    defp datasets do
      {:ok, modules} = :application.get_key(:localize_pad, :modules)

      for module <- modules,
          Code.ensure_loaded?(module),
          {:behaviour, behaviours} <- module.module_info(:attributes),
          Names in behaviours do
        module
      end
    end

    test "is found" do
      names = Enum.map(datasets(), &(&1 |> Module.split() |> List.last()))

      assert Enum.sort(names) ==
               ~w(Calendars Cities Currencies Months Units Weekdays Zones)
    end

    test "answers each of its names, none longer than it says" do
      for dataset <- datasets(), locale <- @locales do
        longest = dataset.maximum_length(locale)
        names = for {{:exact, name}, value} <- dataset.rows(locale), do: {name, value}

        assert match?([_ | _], names)

        for {name, value} <- names do
          assert {dataset, dataset.resolve(name, locale)} == {dataset, {:ok, value}}
          assert String.length(name) <= longest
        end
      end
    end

    test "answers the same for a locale however it is given" do
      {:ok, tag} = Localize.validate_locale("de-AT")

      for dataset <- datasets(), locale <- ["de", "de-AT", tag] do
        {{:exact, name}, value} =
          Enum.find(dataset.rows(:de), &match?({{:exact, _name}, _value}, &1))

        assert dataset.resolve(name, locale) == {:ok, value}
        assert dataset.maximum_length(locale) == dataset.maximum_length(:de)
      end
    end

    test "answers what is not a name, and never raises" do
      long = String.duplicate("a", 10_000)

      for dataset <- datasets(),
          junk <- [nil, "", " ", :"", 7, %{}, [], <<"Z", 255, "rich">>, long],
          locale <- [:en, :ja, nil, "", <<255>>, "not a locale", :"", 3] do
        assert {dataset, junk, dataset.resolve(junk, locale)} == {dataset, junk, :error}
      end
    end

    test "says where its names come from" do
      for dataset <- datasets() do
        {:docs_v1, _line, _language, _format, %{"en" => text}, _metadata, _docs} =
          Code.fetch_docs(dataset)

        assert text =~ "## Where the names come from"
      end
    end
  end
end
