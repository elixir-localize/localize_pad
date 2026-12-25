defmodule LocalizePad.CurrencyConversionTest do
  use ExUnit.Case, async: true

  alias LocalizePad.{Currency, Sheet}

  defp answer(source, locale) do
    [line] = Sheet.new(source, locale: locale).lines

    line.formatted || line.error
  end

  describe "naming the currency to convert to" do
    # No rates are configured in the suite, so a resolved target reports that it
    # has no rate. That is the assertion: `{:no_exchange_rate, :EUR, :AUD}` says
    # the *target* was understood, where an unresolved one would leave the line
    # as prose and hand back the original amount.
    test "an ISO code" do
      assert answer("200 EUR in AUD", "en") == {:no_exchange_rate, :EUR, :AUD}
    end

    test "the name CLDR gives it, singular or plural" do
      assert answer("200 EUR in Australian dollar", "en") == {:no_exchange_rate, :EUR, :AUD}
      assert answer("200 EUR in Australian dollars", "en") == {:no_exchange_rate, :EUR, :AUD}
    end

    test "and that name in the reader's own language" do
      assert answer("200 EUR in australische Dollar", "de") == {:no_exchange_rate, :EUR, :AUD}
    end

    test "the reader's own currency, without naming it" do
      # The territory decides which, exactly as it decides whether a distance
      # is miles.
      assert answer("200 EUR in preferred currency", "en-AU") == {:no_exchange_rate, :EUR, :AUD}
      assert answer("200 EUR in local currency", "en-AU") == {:no_exchange_rate, :EUR, :AUD}
    end

    test "which is a no-op when the reader already uses it" do
      assert answer("200 EUR in preferred currency", "de") == "200,00 €"
    end
  end

  describe "currency names are ordinary words too" do
    test "so they only count where the answer belongs" do
      # `dollar`, `pound`, `real` and `won` are words people write. Claiming
      # them anywhere would turn prose into money.
      assert answer("19 + 22 for the dollar menu", "en") == "41"
      assert answer("200 EUR for australian dollars", "en") == "€200.00"
    end

    test "and an unrecognised target leaves the line as prose" do
      # `200 EUR in breakfast` is two hundred euros *on* breakfast, which is
      # the same reading that makes `19 + 22 in cash` forty-one.
      assert answer("200 EUR in breakfast", "en") == "€200.00"
    end
  end

  describe "a name whose words mean something else on their own" do
    # Resolved is all this can say without rates: the refusal names the
    # currency the line asked for.
    defp target(line, locale) do
      [%{error: {:no_exchange_rate, :USD, code}}] = Sheet.new(line, locale: locale).lines

      code
    end

    test "a unit of weight" do
      assert target("100 USD in British pounds", :en) == :GBP
      assert target("100 USD in Egyptian pounds", :en) == :EGP
      assert target("100 USD in St. Helena pounds", :en) == :SHP
      assert target("100 USD in Britische Pfund", :de) == :GBP
      assert target("100 USD en livres sterling", :fr) == :GBP
      assert target("100 USD en libras esterlinas", :es) == :GBP
      assert target("100 USD を英国ポンドに", :ja) == :GBP
    end

    test "a time zone, a calendar, and a preposition" do
      assert target("100 USD in New Zealand dollars", :en) == :NZD
      assert target("100 USD in Indian rupees", :en) == :INR
      assert target("100 USD en dollars de Hong Kong", :fr) == :HKD
      assert target("100 USD in troy ounces of gold", :en) == :XAU
    end

    test "a bracket" do
      assert target("100 USD in CFA-Franc (BEAC)", :de) == :XAF
    end

    test "in a sheet whose money is on another line" do
      [_price, line] = Sheet.new("price = 100 USD\nprice in British pounds", locale: :en).lines

      assert line.error == {:no_exchange_rate, :USD, :GBP}
    end

    test "what follows the name is still read" do
      {:ok, tokens} =
        LocalizePad.Tokenizer.tokenize("100 USD in British pounds + 5 GBP", locale: :en)

      assert Enum.map(tokens, & &1.kind) == [:money, :keyword, :currency, :operator, :money]
    end

    test "the parts keep their own meaning without the whole" do
      assert answer("5 kg in pounds", "en") == "11.023113 pounds"
      assert answer("6pm Sydney in New Zealand", "en") == "8:00\u202FPM"
    end

    test "a price by weight is not answered in weight" do
      # `100 USD per kg in British pounds` answered `$45.36/pound`.
      [line] = Sheet.new("100 USD per kg in British pounds", locale: :en).lines

      assert line.formatted == nil
    end
  end

  describe "a currency named without its country" do
    defp bare(line, locale) do
      line = line |> Sheet.new(locale: locale) |> Map.fetch!(:lines) |> List.last()
      {:no_exchange_rate, :EUR, code} = line.error

      code
    end

    test "is the one its symbol means" do
      assert bare("100 EUR in dollars", :en) == :USD
      assert bare("100 EUR in pounds", :en) == :GBP
      assert bare("100 EUR in pounds sterling", :en) == :GBP
      assert bare("100 EUR in yen", :en) == :JPY
    end

    test "unless the reader has one of their own by that name" do
      assert bare("100 EUR in dollars", :"en-AU") == :AUD
      assert bare("100 EUR in dollars", :"en-GB") == :USD
      assert bare("100 EUR in rupees", "en-PK") == :PKR
      assert bare("100 EUR in pounds", "en-EG") == :EGP
      # `Kenyan shilling` holds the letters of `yen`, but not the word.
      assert bare("100 EUR in yen", "en-KE") == :JPY
    end

    test "is read in each language, accents or not" do
      assert bare("100 EUR in Pfund", :de) == :GBP
      assert bare("100 EUR en livres", :fr) == :GBP
      assert bare("100 EUR en dólares", :es) == :USD
      assert bare("100 EUR en dolares", :es) == :USD
      assert bare("100 EUR をドルに", :ja) == :USD
      assert bare("100 EUR をポンドに", :ja) == :GBP
    end

    test "is read when the money is on another line" do
      assert bare("price = 100 EUR\nprice in pounds", :en) == :GBP
      assert bare("price = 100 EUR\nprice in dollars", :en) == :USD
    end

    test "leaves a pound a weight when there is no money" do
      assert answer("5 kg in pounds", "en") == "11.023113 pounds"
      assert answer("5 kg in Pfund", "de") == "11,023113 Pfund"

      box = Sheet.new("box = 5 kg\nbox in pounds", locale: :en).lines |> List.last()
      assert box.formatted == "11.023113 pounds"
    end

    test "never makes money of a weight's abbreviation" do
      for line <- ["100 USD in lb", "100 USD in lbs"] do
        [line] = Sheet.new(line, locale: :en).lines
        assert line.error == {:cannot_convert, :USD, "pound"}
      end
    end

    test "needs no rate for the currency the money is already in" do
      assert answer("100 USD in dollars", "en") == "$100.00"
      assert answer("100 GBP in pounds", "en-GB") == "£100.00"
    end

    test "is not an ordinary word that a currency happens to share" do
      assert answer("100 EUR in real terms", "en") == "€100.00"
      assert Currency.resolve_name("mark", :en) == :error
      assert Currency.resolve_name("francs", :en) == :error
    end
  end

  describe "the name index is CLDR's, not ours" do
    test "every locale names every currency" do
      assert Currency.resolve_name("australian dollar", :en) == {:ok, :AUD}
      assert Currency.resolve_name("australischer dollar", :de) == {:ok, :AUD}
      assert Currency.resolve_name("yen japonais", :fr) == {:ok, :JPY}
      assert Currency.resolve_name("euro", :es) == {:ok, :EUR}
    end

    test "and a word that names none is refused" do
      assert Currency.resolve_name("breakfast", :en) == :error
    end
  end
end
