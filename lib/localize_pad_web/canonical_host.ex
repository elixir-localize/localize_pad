defmodule LocalizePadWeb.CanonicalHost do
  @moduledoc """
  Redirects a reader who arrives on any host but the canonical one.

  The app answers to more than one name. Fly gives every app a
  `<name>.fly.dev` hostname besides the domain it is served from, and
  `:check_origin` allows only the host in the endpoint's `:url`. A page
  fetched from the other name therefore renders — it is server-rendered
  HTML — and then has every socket connection refused, so it looks like it
  works and does nothing at all, while the client retries forever.

  Redirecting sends the reader to the name the socket will accept. The
  canonical host is the endpoint's own `:url` host, so it cannot drift from
  the one `:check_origin` compares against.

  The redirect is switched on by `:canonical_host_redirect` in the
  `:localize_pad` application environment, which `config/runtime.exs` sets
  in production alone. Development and test answer to whatever host the
  request names, so it is off there.

  """

  @behaviour Plug

  import Plug.Conn

  # A redirect is for a reader following a link, so only the methods a
  # reader's browser uses are redirected. Anything else — a stray longpoll
  # POST to the wrong name — keeps the refusal it has earned.
  @methods ~w(GET HEAD)

  @impl Plug
  def init(options) do
    options
  end

  @impl Plug
  def call(conn, _options) do
    redirect(conn, canonical_host())
  end

  defp redirect(%Plug.Conn{method: method, host: host} = conn, canonical)
       when is_binary(canonical) and method in @methods and host != canonical do
    conn
    |> put_resp_header("location", canonical_url(conn))
    |> put_resp_content_type("text/plain")
    |> send_resp(:moved_permanently, "This sheet lives at #{canonical}.")
    |> halt()
  end

  defp redirect(conn, _canonical) do
    conn
  end

  defp canonical_host do
    if Application.get_env(:localize_pad, :canonical_host_redirect, false) do
      LocalizePadWeb.Endpoint.host()
    end
  end

  defp canonical_url(%Plug.Conn{request_path: path, query_string: query_string}) do
    LocalizePadWeb.Endpoint.url() <> path <> query(query_string)
  end

  defp query("") do
    ""
  end

  defp query(query_string) do
    "?" <> query_string
  end
end
