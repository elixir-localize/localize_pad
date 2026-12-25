defmodule LocalizePad.Almanac.ZoneTable do
  @moduledoc """
  Reads `zone.tab`, IANA's table of the city each time zone is named for.

  A row is a country, the city's coordinates, the zone and sometimes a comment,
  separated by tabs. The comment is a hint for people choosing a zone and IANA
  rewords it freely, so it is not read.

  `LocalizePad.Almanac.Cities` reads the table in `priv/almanac` when it
  compiles, and `mix almanac.download_cities` reads a new one before it
  replaces it.

  """

  @row ~r/^([A-Z]{2})\t([-+]\d{4}(?:\d\d)?[-+]\d{5}(?:\d\d)?)\t([A-Za-z0-9_+\-\/]+)(?:\t|$)/

  @typedoc "Each zone, with its country and the coordinates as IANA writes them."
  @type t :: %{String.t() => {country :: String.t(), point :: String.t()}}

  @doc """
  Reads the text of a table.

  ### Arguments

  * `text` is the contents of a `zone.tab`.

  ### Returns

  * `{:ok, table}`, or

  * `{:error, {:malformed_row, row}}` for a row that is not one, or

  * `{:error, :no_rows}` when there are none.

  ### Examples

      iex> LocalizePad.Almanac.ZoneTable.parse("# A comment\\nAD\\t+4230+00131\\tEurope/Andorra\\n")
      {:ok, %{"Europe/Andorra" => {"AD", "+4230+00131"}}}

      iex> LocalizePad.Almanac.ZoneTable.parse("<html>\\n")
      {:error, {:malformed_row, "<html>"}}

  """
  @spec parse(String.t()) ::
          {:ok, t()} | {:error, {:malformed_row, String.t()} | :no_rows}
  def parse(text) when is_binary(text) do
    text
    |> String.split(["\r\n", "\n"], trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Enum.reduce_while({:ok, %{}}, &add_row/2)
    |> some_rows()
  end

  defp add_row(row, {:ok, table}) do
    case Regex.run(@row, row) do
      [_row, country, point, zone] -> {:cont, {:ok, Map.put(table, zone, {country, point})}}
      nil -> {:halt, {:error, {:malformed_row, row}}}
    end
  end

  defp some_rows({:ok, table}) when table == %{} do
    {:error, :no_rows}
  end

  defp some_rows(result) do
    result
  end

  @doc """
  What is different between two tables.

  ### Arguments

  * `old` and `new` are tables, as `parse/1` returns them.

  ### Returns

  * A map with the zones that are `:added`, `:removed` and `:changed`, each a
    sorted list. A zone is changed when its country or coordinates are.

  ### Example

      iex> old = %{"A/B" => {"AD", "+4230+00131"}, "A/C" => {"AD", "+4230+00131"}}
      iex> new = %{"A/B" => {"AD", "+4231+00131"}, "A/D" => {"AD", "+4230+00131"}}
      iex> LocalizePad.Almanac.ZoneTable.changes(old, new)
      %{added: ["A/D"], removed: ["A/C"], changed: ["A/B"]}

  """
  @spec changes(t(), t()) :: %{
          added: [String.t()],
          removed: [String.t()],
          changed: [String.t()]
        }
  def changes(old, new) when is_map(old) and is_map(new) do
    changed = for {zone, row} <- new, is_map_key(old, zone), old[zone] != row, do: zone

    %{
      added: only_in(new, old),
      removed: only_in(old, new),
      changed: Enum.sort(changed)
    }
  end

  defp only_in(table, other) do
    table
    |> Map.drop(Map.keys(other))
    |> Map.keys()
    |> Enum.sort()
  end
end
