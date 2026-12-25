defmodule LocalizePad.Almanac.CurrenciesTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Currencies

  doctest LocalizePad.Almanac.Currencies

  test "every plural form is a name" do
    assert Currencies.resolve("Australian dollar") == {:ok, :AUD}
    assert Currencies.resolve("Australian dollars") == {:ok, :AUD}
  end

  test "a name is read in the reader's language and no other" do
    assert Currencies.resolve("yen japonais", :fr) == {:ok, :JPY}
    assert Currencies.resolve("yen japonais", :de) == :error
    assert Currencies.resolve("Australian dollars", :de) == :error
  end

  test "a name may be typed without its accents, in any case" do
    assert Currencies.resolve("dólares australianos", :es) == {:ok, :AUD}
    assert Currencies.resolve("DOLARES AUSTRALIANOS", :es) == {:ok, :AUD}
  end

  test "a symbol or a code is not a name" do
    for marker <- ["$", "€", "USD", "usd"] do
      assert Currencies.resolve(marker) == :error
    end
  end

  test "text that names no currency is refused, whatever is in it" do
    for name <- ["", "breakfast", <<255, 254>>, String.duplicate("a", 5000)] do
      assert Currencies.resolve(name, :de) == :error
    end
  end

  test "what is not a code has no names" do
    for junk <- [nil, "AUD", :"", 7, %{}] do
      assert LocalizePad.Almanac.Currencies.names(junk) == []
    end
  end
end
