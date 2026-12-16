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
      # German carries five case forms of each ordinal where English carries
      # one, so it holds several times as many. A relation rather than a
      # count: the exact number moves whenever the spelled range does, and it
      # was 28 against `@spelled_ordinals 1..5`.
      german = map_size(Lexicon.recurrence(:de).ordinals)
      english = map_size(Lexicon.recurrence(:en).ordinals)

      assert german > english * 3
    end
  end

  describe "the numbers a locale can spell" do
    # Every day a month has, so a spelled day reaches the same days a written
    # one does. It stopped at five, which left `twenty-first of June` reading
    # as June with the day dropped.
    test "run to thirty-one, not to five" do
      assert Lexicon.ordinal("twenty-first", :en) == {:ok, 21}
      assert Lexicon.ordinal("thirty-first", :en) == {:ok, 31}
      assert Lexicon.ordinal("twelfth", :en) == {:ok, 12}
    end

    # CLDR spells a German compound with soft hyphens in it — 21 is
    # `ein\u00ADund\u00ADzwanzigster` — so a key built by downcasing alone is one
    # no reader can type. Nothing below six carries them, which is why this
    # was invisible while the range stopped at five.
    test "and carry no character a reader cannot type" do
      assert Lexicon.ordinal("einundzwanzigster", :de) == {:ok, 21}
      assert Lexicon.ordinal("einundzwanzigste", :de) == {:ok, 21}

      for locale <- LocalizePad.Locales.Baked.locales() do
        keys = Map.keys(Lexicon.recurrence(locale).ordinals)

        assert Enum.filter(keys, &Regex.match?(~r/\p{Cf}/u, &1)) == []
      end
    end
  end
end
