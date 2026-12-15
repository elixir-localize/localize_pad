defmodule LocalizePad.LexiconTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Lexicon

  doctest LocalizePad.Lexicon

  describe "a regional tag reads its language's vocabulary" do
    # CLDR holds RBNF against the language alone, so `en-GB` and `en-AU` have
    # none of their own, and unlike every other locale key `Locale.get/2`
    # does not walk up to the parent for it. Reading the tag as it stood gave
    # those two no spelled ordinals at all: 1 against English's 6, and 13
    # intervals against 17.
    test "a spelled ordinal is read under a regional tag" do
      assert Lexicon.ordinal("first", :"en-GB") == {:ok, 1}
      assert Lexicon.ordinal("second", :"en-GB") == {:ok, 2}
      assert Lexicon.ordinal("fourth", :"en-AU") == {:ok, 4}
      assert Lexicon.ordinal("last", :"en-GB") == {:ok, -1}
    end

    test "and so is a spelled interval" do
      assert Lexicon.interval("second", :"en-GB") == {:ok, 2}
      assert Lexicon.interval("third", :"en-AU") == {:ok, 3}
      assert Lexicon.interval("two", :"en-GB") == {:ok, 2}
      assert Lexicon.interval("other", :"en-GB") == {:ok, 2}
    end

    # The regional tables hold English's vocabulary entire, not a subset of
    # it, which is the whole claim the fix makes.
    test "the regional tables match their language's in every key" do
      english = Lexicon.recurrence(:en)

      for locale <- [:"en-GB", :"en-AU"] do
        assert Lexicon.recurrence(locale) == english
      end
    end
  end

  describe "a locale with vocabulary of its own keeps it" do
    # The fallback must not reach a locale that has its own rule sets, and
    # German is the one that would show it: five case forms of each ordinal.
    test "an inflected locale is untouched" do
      assert Lexicon.ordinal("zweite", :de) == {:ok, 2}
      assert Lexicon.ordinal("zweiten", :de) == {:ok, 2}
      assert Lexicon.ordinal("segundo", :es) == {:ok, 2}
      assert Lexicon.ordinal("deuxième", :fr) == {:ok, 2}
      assert map_size(Lexicon.recurrence(:de).ordinals) == 28
    end
  end
end
