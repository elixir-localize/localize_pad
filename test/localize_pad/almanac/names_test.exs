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

  test "a locale is matched to the one whose names it reads" do
    {:ok, tag} = Localize.validate_locale("de-AT")

    assert Enum.map([:de, "de", :"de-AT", tag], &Names.locale_id/1) == [:de, :de, :de, :de]
    assert Enum.map(["not a locale", nil], &Names.locale_id/1) == [:en, :en]
  end
end
