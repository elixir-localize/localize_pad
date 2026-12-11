defmodule LocalizePadWeb.CanonicalHostTest do
  @moduledoc """
  The canonical host redirect.

  The endpoint's test host is `localhost`, so a conn built for any other
  name stands in for a reader arriving on the `.fly.dev` hostname.

  """

  # The redirect is switched by application environment, which is global.
  use ExUnit.Case, async: false

  import Plug.Test
  import Plug.Conn

  alias LocalizePadWeb.CanonicalHost

  setup context do
    if context[:redirecting] do
      Application.put_env(:localize_pad, :canonical_host_redirect, true)
      on_exit(fn -> Application.delete_env(:localize_pad, :canonical_host_redirect) end)
    end

    :ok
  end

  defp call(method, url) do
    CanonicalHost.call(conn(method, url), CanonicalHost.init([]))
  end

  describe "when a canonical host is configured" do
    @describetag :redirecting

    test "a reader on another host is sent to the canonical one" do
      conn = call(:get, "https://localize-pad.fly.dev/")

      assert conn.status == 301
      assert conn.halted
      assert get_resp_header(conn, "location") == ["http://localhost:4000/"]
    end

    test "the path and the query are carried across" do
      conn = call(:get, "https://localize-pad.fly.dev/sheet?locale=de&units=metric")

      assert get_resp_header(conn, "location") ==
               ["http://localhost:4000/sheet?locale=de&units=metric"]
    end

    test "a reader already on the canonical host is left alone" do
      conn = call(:get, "http://localhost/sheet")

      refute conn.halted
      assert is_nil(conn.status)
    end

    test "a HEAD request is redirected, as a reader's browser may send one" do
      conn = call(:head, "https://localize-pad.fly.dev/")

      assert conn.status == 301
    end

    test "anything but a GET or a HEAD keeps the refusal it has earned" do
      conn = call(:post, "https://localize-pad.fly.dev/live/longpoll")

      refute conn.halted
      assert is_nil(conn.status)
    end
  end

  describe "the endpoint pipeline" do
    @describetag :redirecting

    test "redirects before it serves a static file or reaches the router" do
      conn =
        :get
        |> conn("https://localize-pad.fly.dev/assets/css/app.css")
        |> LocalizePadWeb.Endpoint.call(LocalizePadWeb.Endpoint.init([]))

      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["http://localhost:4000/assets/css/app.css"]
    end
  end

  describe "when no canonical host is configured" do
    test "every host is answered as it stands, which is what development wants" do
      conn = call(:get, "https://localize-pad.fly.dev/")

      refute conn.halted
      assert is_nil(conn.status)
    end
  end
end
