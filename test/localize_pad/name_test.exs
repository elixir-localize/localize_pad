defmodule LocalizePad.NameTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Name

  describe "normalize/1" do
    test "lowercases and trims" do
      assert Name.normalize("  Port Moresby  ") == "port moresby"
    end

    test "drops the format characters CLDR writes into a name" do
      # The German exemplar city for `Atlantic/Reykjavik` carries a soft
      # hyphen where the word may break. Nobody types one, so a name that
      # holds it has to reach the table without it.
      assert Name.normalize("Reykja­vík") == "reykjavík"
      assert Name.normalize("a‍b") == "ab"
    end

    test "leaves an accent alone" do
      assert Name.normalize("Zürich") == "zürich"
    end
  end

  describe "fold/1" do
    test "folds the accents off a Latin name" do
      assert Name.fold("Zürich") == "zurich"
      assert Name.fold("Bogotá") == "bogota"
      assert Name.fold("São Paulo") == "sao paulo"
      assert Name.fold("dólares australianos") == "dolares australianos"
    end

    test "normalizes as well, so a folded name is also stripped and lowered" do
      assert Name.fold("  Reykja­vík ") == "reykjavik"
    end

    test "leaves a name with no accents exactly as it is" do
      assert Name.fold("port moresby") == "port moresby"
    end

    test "does not touch a Japanese voiced consonant" do
      # Kana writes a voiced consonant as a base and a combining mark — `ダ` is
      # `タ` followed by U+3099 — so folding marks everywhere would turn
      # Amsterdam into a different word. These are the names of real zones.
      assert Name.fold("アムステルダム") == "アムステルダム"
      assert Name.fold("ジャカルタ") == "ジャカルタ"
      assert Name.fold("ベルリン") == "ベルリン"
      assert Name.fold("東京") == "東京"
    end
  end

  describe "text that is not text" do
    # Every word of every line reaches these two, and a line pasted from
    # somewhere with another encoding is not valid UTF-8. A Unicode pattern
    # raises on it rather than failing, so both have to step around it.
    @invalid <<"Z", 0xC3, 0xBC, 0xFF, "rich">>

    test "normalize/1 does not raise" do
      assert Name.normalize(@invalid) == <<"z", 0xC3, 0xBC, 0xFF, "rich">>
    end

    test "fold/1 does not raise" do
      assert Name.fold(@invalid) == <<"z", 0xC3, 0xBC, 0xFF, "rich">>
    end

    test "a truncated character does not raise either" do
      assert Name.fold(<<"Z", 0xC3>>) == <<"z", 0xC3>>
    end
  end

  describe "folded_index/1" do
    test "keys a table by its folded names" do
      index = Name.folded_index(%{"bogotá" => "America/Bogota"})

      assert index == %{"bogota" => "America/Bogota"}
    end

    test "keeps the first name by sort order when two fold to one" do
      index = Name.folded_index(%{"a" => :first, "á" => :second})

      assert index == %{"a" => :first}
    end
  end
end
