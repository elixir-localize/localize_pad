defmodule LocalizePad.JSONTest do
  use ExUnit.Case, async: true

  doctest LocalizePad.JSON

  alias LocalizePad.JSON

  describe "the three functions Phoenix asks a json_library for" do
    # Phoenix and LiveView call exactly these, and nothing else, on the
    # configured `:json_library`.
    test "are all exported with the arity Phoenix calls" do
      Code.ensure_loaded!(JSON)

      assert function_exported?(JSON, :encode!, 1)
      assert function_exported?(JSON, :encode_to_iodata!, 1)
      assert function_exported?(JSON, :decode!, 1)
    end

    test "Phoenix is configured to use this module" do
      assert Phoenix.json_library() == JSON
    end

    test "encode_to_iodata! returns iodata rather than a binary" do
      encoded = JSON.encode_to_iodata!(%{"n" => 1})

      assert is_list(encoded)
      assert IO.iodata_to_binary(encoded) == ~s({"n":1})
    end
  end

  describe "nil and null" do
    # `:json` writes an unrecognised atom as a string, so without the encoder
    # callback a nil assign reaches the browser as the string "nil". The
    # decoder is the mirror: `:json` hands back `:null` unless told otherwise.
    test "nil is written as null, not as the string \"nil\"" do
      assert JSON.encode!(%{"answer" => nil}) == ~s({"answer":null})
      assert JSON.encode!([nil, 1]) == "[null,1]"
    end

    test "null is read as nil, not as the atom :null" do
      assert JSON.decode!(~s({"answer": null})) == %{"answer" => nil}
      assert JSON.decode!("[null]") == [nil]
    end

    test "nil survives a round trip in a nested structure" do
      term = %{"a" => nil, "b" => [1, nil, %{"c" => nil}]}

      assert term |> JSON.encode!() |> JSON.decode!() == term
    end

    test "true and false are unaffected" do
      # Compared after decoding, since a map's key order is not guaranteed.
      assert JSON.encode!(%{"t" => true}) == ~s({"t":true})
      assert JSON.encode!(%{"f" => false}) == ~s({"f":false})
      assert JSON.decode!(~s({"t":true,"f":false})) == %{"t" => true, "f" => false}
    end

    test "an atom that is not nil is still written as a string" do
      assert JSON.encode!(%{"kind" => :temporal}) == ~s({"kind":"temporal"})
    end
  end

  describe "invalid input" do
    test "trailing bytes are refused rather than ignored" do
      # `:json.decode/3` returns what it could not read instead of raising, so
      # `{} x` would otherwise look like a successful decode of `%{}`.
      assert_raise ArgumentError, fn -> JSON.decode!("{} x") end
      assert_raise ArgumentError, fn -> JSON.decode!("[1,2] [3]") end
    end

    test "malformed JSON raises" do
      assert_raise ErlangError, fn -> JSON.decode!("{") end
      assert_raise ErlangError, fn -> JSON.decode!("") end
    end

    test "a term with no JSON form raises rather than encoding to nonsense" do
      # `:json` raises `{:unsupported_type, term}` where Jason raised a
      # `Protocol.UndefinedError`, so anything rescuing the latter around an
      # encode would no longer catch it. Nothing in this project does.
      assert_raise ErlangError, fn -> JSON.encode!({:a, :tuple}) end
    end
  end
end
