defmodule LocalizePad.UnitsTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Units

  describe "a unit name shorter than three characters" do
    # The index drops a name of one or two letters, because in an alphabetic
    # script that is an abbreviation rather than a word and collides with
    # ordinary prose more often than it helps.
    test "is still dropped where it is written in letters" do
      assert Units.resolve("em", :de) == :error
      assert Units.resolve("°R", :fr) == :error
    end

    # The same rule read against Japanese dropped 44 of its 230 names, its
    # whole vocabulary of time among them, because every Japanese unit of time
    # is written in one or two characters. A length is a Latin measure of how
    # much a name says.
    test "is a whole word where one character is one" do
      assert Units.resolve("日", :ja) == {:ok, "day"}
      assert Units.resolve("年", :ja) == {:ok, "year"}
      assert Units.resolve("分", :ja) == {:ok, "minute"}
      assert Units.resolve("秒", :ja) == {:ok, "second"}
      assert Units.resolve("時間", :ja) == {:ok, "hour"}
      assert Units.resolve("週間", :ja) == {:ok, "week"}
      assert Units.resolve("か月", :ja) == {:ok, "month"}
    end

    # Not only time. A sheet could not weigh a tonne or measure a temperature
    # either, and those names were dropped by the same rule.
    test "which was never only about time" do
      assert Units.resolve("トン", :ja) == {:ok, "tonne"}
      assert Units.resolve("度", :ja) == {:ok, "degree"}
      assert Units.resolve("馬力", :ja) == {:ok, "horsepower"}
      assert Units.resolve("光年", :ja) == {:ok, "light-year"}
      assert Units.resolve("海里", :ja) == {:ok, "nautical-mile"}
    end

    # Where two units share a name the simpler identifier wins, which is what
    # a reader writing it means. `分` is both a minute and an arc-minute.
    test "and resolves to the simpler of two units that share it" do
      assert Units.resolve("分", :ja) == {:ok, "minute"}
      assert Units.resolve("秒", :ja) == {:ok, "second"}
      assert Units.resolve("日", :ja) == {:ok, "day"}
    end
  end

  describe "the Japanese month counter" do
    # CLDR records `か月` and a reader types `ヶ月`, with `ヵ月`, `カ月` and `ケ月`
    # all in use and `箇月` the character the small kana stand in for. The
    # glyph differs, the word does not.
    test "is the same word however it is spelled" do
      for counter <- ~w(か ヶ ヵ カ ケ 箇) do
        assert Units.resolve(counter <> "月", :ja) == {:ok, "month"}
      end
    end

    # Bounded to the one name that needs it: `か月` is the only Japanese unit
    # name containing `か` at all, so no invented spelling can reach another
    # unit, and none can displace a name CLDR wrote.
    test "and invents no spelling of anything else" do
      assert Units.resolve("ヶ", :ja) == :error
      assert Units.resolve("月", :ja) == :error
    end
  end

  describe "a locale written in letters" do
    # The index is unchanged for every one of them, which is the point: this
    # measures the script rather than guessing at a language.
    test "keeps the vocabulary it already had" do
      assert Units.resolve("Wochen", :de) == {:ok, "week"}
      assert Units.resolve("Woche", :de) == {:ok, "week"}
      assert Units.resolve("Tagen", :de) == {:ok, "day"}
      assert Units.resolve("semaine", :fr) == {:ok, "week"}
      assert Units.resolve("meses", :es) == {:ok, "month"}
    end

    test "and still refuses what was never a unit" do
      assert Units.resolve("Frühstück", :de) == :error
      assert Units.resolve("petit-déjeuner", :fr) == :error
    end
  end
end
