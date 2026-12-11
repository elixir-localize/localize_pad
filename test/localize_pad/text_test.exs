defmodule LocalizePad.TextTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Text

  describe "scrub/1" do
    test "returns valid text unchanged" do
      assert Text.scrub("Zürich") == "Zürich"
      assert Text.scrub("東京の日の出") == "東京の日の出"
      assert Text.scrub("") == ""
    end

    test "replaces a byte that is not valid UTF-8" do
      assert Text.scrub(<<"Z", 0xFF, "rich">>) == "Z�rich"
    end

    test "replaces a bare continuation byte" do
      assert Text.scrub(<<0x80>>) == "�"
    end

    test "replaces a truncated character" do
      assert Text.scrub(<<"Z", 0xC3>>) == "Z�"
    end

    test "keeps the valid characters either side of a bad byte" do
      assert Text.scrub(<<"Z", 0xC3, 0xBC, 0xFF, "rich">>) == "Zü�rich"
    end

    test "replaces each byte of a run" do
      assert Text.scrub(<<"a", 0xFF, 0xFE, 0xFD, "b">>) == "a���b"
    end

    test "always answers valid text" do
      for bad <- [
            <<0xFF>>,
            <<0x80>>,
            <<"Z", 0xC3>>,
            <<0xFF, 0xFF>>,
            <<"a", 0xED, 0xA0, 0x80, "b">>
          ] do
        assert String.valid?(Text.scrub(bad))
      end
    end
  end

  describe "the entry points a sheet's text arrives through" do
    # Every one of these reads text with Unicode patterns, which raise on bytes
    # that are not valid UTF-8 rather than failing. A line pasted from
    # somewhere with another encoding must not take the page down.
    @damaged <<"2 + 2 ", 0xFF>>

    test "Sheet.new/2 computes a damaged line rather than raising" do
      [line] = LocalizePad.Sheet.new(@damaged, locale: :en).lines

      assert line.formatted == "4"
    end

    test "Line.classify/3 classifies a damaged line" do
      line = LocalizePad.Line.classify(0, @damaged, :en)

      assert line.kind == :expression
    end

    test "Tokenizer.tokenize/2 tokenizes damaged text" do
      assert {:ok, tokens} = LocalizePad.Tokenizer.tokenize(@damaged, locale: :en)
      assert is_list(tokens)
    end

    test "a damaged line does not stop the lines around it" do
      source = Enum.join(["3 + 4", @damaged, "10 * 2"], "\n")
      formatted = LocalizePad.Sheet.new(source, locale: :en).lines |> Enum.map(& &1.formatted)

      assert formatted == ["7", "4", "20"]
    end
  end
end
