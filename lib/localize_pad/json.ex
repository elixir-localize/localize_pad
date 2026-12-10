defmodule LocalizePad.JSON do
  @moduledoc """
  JSON encoding and decoding for Phoenix, over Erlang's `:json`.

  Phoenix and LiveView ask their configured `:json_library` for three
  functions — `decode!/1`, `encode!/1` and `encode_to_iodata!/1` — and this
  module supplies them from OTP's own `:json`, so the project carries no
  third-party JSON encoder.

  Two behaviours of `:json` are corrected here, both of which would otherwise
  reach the browser:

  * `:json.encode/1` writes the atom `nil` as the string `"nil"`, so every nil
    assign would arrive as `"nil"` rather than `null`.

  * `:json.decode/1` returns a JSON `null` as the atom `:null`, where the rest
    of Elixir expects `nil`.

  `:json` arrived in OTP 27, which this project requires in any case: Tempo
  does not run on OTP 26, and the CI matrix has no row below 27.
  """

  @doc """
  Encodes a term as a JSON binary.

  ### Arguments

  * `term` is any term `:json` can encode — a map, list, binary, number,
    boolean or `nil`.

  ### Returns

  * The JSON text as a binary.

  ### Example

      iex> LocalizePad.JSON.encode!(%{"answer" => nil})
      "{\\"answer\\":null}"

  """
  @spec encode!(term()) :: binary()
  def encode!(term) do
    term
    |> encode_to_iodata!()
    |> IO.iodata_to_binary()
  end

  @doc """
  Encodes a term as JSON iodata.

  This is the form Phoenix and LiveView use on the response path, since iodata
  goes to the socket without being flattened first.

  ### Arguments

  * `term` is any term `:json` can encode.

  ### Returns

  * The JSON text as iodata.

  ### Example

      iex> LocalizePad.JSON.encode_to_iodata!(%{"n" => 1}) |> IO.iodata_to_binary()
      "{\\"n\\":1}"

  """
  @spec encode_to_iodata!(term()) :: iodata()
  def encode_to_iodata!(term) do
    :json.encode(term, &encode_value/2)
  end

  @doc """
  Decodes a JSON binary, raising on anything invalid.

  ### Arguments

  * `binary` is the JSON text to decode.

  ### Returns

  * The decoded term, with every JSON `null` as `nil`.

  ### Examples

      iex> LocalizePad.JSON.decode!(~s({"answer": null}))
      %{"answer" => nil}

      iex> LocalizePad.JSON.decode!("[1, 2, 3]")
      [1, 2, 3]

  """
  @spec decode!(binary()) :: term()
  def decode!(binary) do
    # `:json.decode/3` hands back what it could not read rather than refusing
    # it, so trailing bytes would pass unnoticed as a successful decode.
    case :json.decode(binary, :ok, %{null: nil}) do
      {term, :ok, ""} ->
        term

      {_term, :ok, rest} ->
        raise ArgumentError, "unexpected bytes after the JSON value: #{inspect(rest)}"
    end
  end

  # `:json.encode_atom/2` knows `null`, `true` and `false`, and writes every
  # other atom as a string — which turns `nil` into `"nil"`. There is no
  # encode-side option for this: `decode/3` takes a `%{null: nil}` map, but
  # `encode/2` takes only this callback, so `nil` is mapped here to the atom
  # `:json` does recognise. Everything else is left to `:json` itself.
  defp encode_value(nil, encode) do
    :json.encode_atom(:null, encode)
  end

  defp encode_value(value, encode) do
    :json.encode_value(value, encode)
  end
end
