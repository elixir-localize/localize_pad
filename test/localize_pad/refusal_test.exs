defmodule LocalizePad.RefusalTest do
  @moduledoc """
  The messages a refused line shows instead of nothing.

  The sheet cases name their years. A bare `April 12 to June 15` is reversed
  only for part of the year — each end is read into the next year it occurs
  in, so late in the year the first lands in the next one — and a test that
  depended on that would pass today and fail in spring.

  """

  use ExUnit.Case, async: true

  alias LocalizePad.{Refusal, Sheet}

  # The module's examples had no test file to run in before this one, so they
  # were documentation nobody checked.
  doctest LocalizePad.Refusal

  defp answer(source, locale) do
    [line] = Sheet.new(source, locale: locale).lines
    {line.formatted, Refusal.message(line.error, locale: locale)}
  end

  describe "an interval whose ends do not make a span" do
    # Swapping the ends, and nothing about naming the years: since the far end
    # takes its year from the near one, two stated years in the wrong order is
    # the only way left to invert a span, so advising the reader to name them
    # was advising the one thing that still produces this.
    test "an end before its start says so, and what to do" do
      assert Refusal.message({:interval, :order}, locale: :en) ==
               "ends before it starts — swap the ends"

      refute Refusal.message({:interval, :order}, locale: :en) =~ "years"
    end

    # Every locale, because rewording the msgid orphaned four translations and
    # a fuzzy match would have left them saying the old thing.
    test "in each locale, without the years clause" do
      for locale <- [:de, :fr, :es, :ja] do
        message = Refusal.message({:interval, :order}, locale: locale)

        refute is_nil(message)
        refute message == Refusal.message({:interval, :order}, locale: :en)
      end

      assert Refusal.message({:interval, :order}, locale: :de) ==
               "endet vor dem Anfang — vertausche die Enden"
    end

    test "two calendars, and two zones, each name what collided" do
      assert Refusal.message({:interval, :calendars}, locale: :en) ==
               "two calendars in one span — write both ends in one"

      assert Refusal.message({:interval, :zones}, locale: :en) ==
               "two zones in one span — write both ends in one"
    end

    test "the reasons a reader cannot act on still say what the line wanted" do
      for reason <- [:open, :duration, :empty, :not_values] do
        assert Refusal.message({:interval, reason}, locale: :en) ==
                 "not a span — try two dates, earliest first"
      end
    end

    test "every reason has a message, so no interval refusal is ever blank" do
      reasons = [:order, :calendars, :zones, :open, :duration, :empty, :not_values]

      for reason <- reasons, locale <- [:en, :de, :es, :fr, :ja] do
        message = Refusal.message({:interval, reason}, locale: locale)

        assert is_binary(message), "#{locale} has nothing for #{reason}"
        refute message == ""
      end
    end
  end

  describe "the message is the reader's own language" do
    test "German, Spanish, French and Japanese each have their own words" do
      messages =
        for locale <- [:en, :de, :es, :fr, :ja] do
          Refusal.message({:interval, :order}, locale: locale)
        end

      assert length(Enum.uniq(messages)) == 5
      assert Refusal.message({:interval, :order}, locale: :de) =~ "endet vor dem Anfang"
      assert Refusal.message({:interval, :order}, locale: :fr) =~ "se termine avant de commencer"
    end
  end

  describe "a line in a sheet" do
    # Two different libraries refuse these, and the reader should not be able
    # to tell: `workdays` builds a `Tempo.Interval`, while a bare span asks
    # `Localize.Duration` for the distance between two dates.
    test "a reversed workday count shows the message rather than a blank" do
      assert {nil, "ends before it starts" <> _} =
               answer("workdays from June 15, 2026 to April 12, 2026", :en)
    end

    test "a reversed bare span shows the same message" do
      assert {nil, "ends before it starts" <> _} =
               answer("June 15, 2026 to April 12, 2026", :en)
    end

    test "a span that is the right way round is still answered" do
      assert {"46", nil} = answer("workdays from April 12, 2026 to June 15, 2026", :en)
    end

    test "the sheet's locale reaches the message" do
      assert {nil, "endet vor dem Anfang" <> _} =
               answer("Werktage von 15. Juni 2026 bis 12. April 2026", :de)
    end
  end

  describe "what stays quiet" do
    test "a line of prose says nothing, because every sheet has prose in it" do
      assert is_nil(Refusal.message(:no_expression, locale: :en))
      assert is_nil(Refusal.message(nil, locale: :en))
    end
  end
end
