defmodule LocalizePadWeb.LayoutsTest do
  use LocalizePadWeb.ConnCase, async: true

  alias Reckon.Sheet

  @card Path.expand("../../../assets/social-card.html", __DIR__)

  defp contents(html, name) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("meta[property='#{name}'], meta[name='#{name}']")
    |> LazyHTML.attribute("content")
  end

  describe "the card a link is shown with" do
    test "has a title, a description and a large picture", %{conn: conn} do
      html = html_response(get(conn, ~p"/"), 200)

      assert contents(html, "og:title") == ["LocalizePad"]
      assert contents(html, "og:url") == [url(~p"/")]
      assert contents(html, "twitter:card") == ["summary_large_image"]
      assert [description] = contents(html, "og:description")
      assert contents(html, "description") == [description]
    end

    test "says the same in the tags of X as in the general ones", %{conn: conn} do
      html = html_response(get(conn, ~p"/"), 200)

      for name <- ["title", "description", "image", "image:alt"] do
        assert [content] = contents(html, "twitter:" <> name)
        assert contents(html, "og:" <> name) == [content]
      end
    end

    test "names its picture by a whole address, and the picture is there", %{conn: conn} do
      html = html_response(get(conn, ~p"/"), 200)

      assert [address] = contents(html, "og:image")
      assert %URI{scheme: "http" <> _secure, host: "" <> _host, path: path} = URI.parse(address)

      picture = get(conn, path)

      assert <<0x89, "PNG\r\n", 0x1A, "\n", _length::32, "IHDR", width::32, height::32,
               _rest::binary>> = response(picture, 200)

      assert contents(html, "og:image:width") == [Integer.to_string(width)]
      assert contents(html, "og:image:height") == [Integer.to_string(height)]
    end

    test "has the answers that the sheet gives" do
      rows =
        @card
        |> File.read!()
        |> LazyHTML.from_document()
        |> LazyHTML.query("tr")

      assert Enum.count(rows) == 5

      for row <- rows do
        [locale, source, answer] =
          row
          |> LazyHTML.query("td")
          |> Enum.map(&LazyHTML.text/1)

        [line] = Sheet.new(source, locale: locale).lines

        assert String.replace(line.formatted, "\u00A0", " ") == answer
      end
    end
  end
end
