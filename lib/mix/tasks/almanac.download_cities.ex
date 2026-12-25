defmodule Mix.Tasks.Almanac.DownloadCities do
  @shortdoc "Downloads IANA's table of time zone cities"

  @moduledoc """
  Downloads `zone.tab`, the coordinates and country of the city each time zone
  is named for, into `priv/almanac`.

      mix almanac.download_cities
      mix almanac.download_cities 2026g

  Without a release it takes IANA's latest. The table comes from the same
  archive as the time zone rules, which `mix tz.download` fetches. That task
  leaves this file out and keeps `zone1970.tab`, which has one zone for all the
  places whose clocks have agreed since 1970: no Amsterdam, Stockholm or Oslo.

  A download that is not a zone table is refused and the file is left as it
  was. The zones that were added, removed or moved are listed.

  """

  use Mix.Task

  alias LocalizePad.Almanac.ZoneTable

  @host "https://data.iana.org/time-zones"

  @release ~r/^20[0-9]{2}[a-z]$/

  @impl Mix.Task
  def run(arguments) do
    {:ok, _started} = Application.ensure_all_started(:req)

    release = release(arguments)
    text = release |> download() |> extract(release)
    path = Application.app_dir(:localize_pad, "priv/almanac/zone.tab")

    new = parse!(text, "the zone.tab of #{release}")
    old = path |> File.read!() |> parse!(path)

    File.write!(path, text)
    report(release, new, ZoneTable.changes(old, new))
  end

  defp release([]) do
    "#{@host}/tzdb/version"
    |> get!()
    |> String.trim()
    |> valid_release()
  end

  defp release([release]) do
    valid_release(release)
  end

  defp release(_arguments) do
    Mix.raise("Give one IANA release, such as 2026f, or none for the latest")
  end

  defp valid_release(release) do
    if Regex.match?(@release, release) do
      release
    else
      Mix.raise("#{inspect(release)} is not an IANA release. They are named like 2026f")
    end
  end

  defp download(release) do
    get!("#{@host}/releases/tzdata#{release}.tar.gz")
  end

  # The archive is read in memory, and only this one file taken from it.
  defp extract(archive, release) do
    case :erl_tar.extract({:binary, archive}, [:memory, :compressed, files: [~c"zone.tab"]]) do
      {:ok, [{~c"zone.tab", text}]} -> text
      _no_table -> Mix.raise("There is no zone.tab in the archive of #{release}")
    end
  end

  defp get!(url) do
    case Req.get(url, raw: true) do
      {:ok, %Req.Response{status: 200, body: body}} -> body
      {:ok, %Req.Response{status: status}} -> Mix.raise("#{url} answered #{status}")
      {:error, exception} -> Mix.raise("#{url}: #{Exception.message(exception)}")
    end
  end

  defp parse!(text, source) do
    case ZoneTable.parse(text) do
      {:ok, table} -> table
      {:error, reason} -> Mix.raise("Could not read #{source}: #{inspect(reason)}")
    end
  end

  defp report(release, table, changes) do
    Mix.shell().info("priv/almanac/zone.tab is from #{release}, with #{map_size(table)} zones")

    for kind <- [:added, :removed, :changed], zone <- changes[kind] do
      Mix.shell().info("  #{kind}: #{zone}")
    end

    :ok
  end
end
