defmodule LocalizePad.Almanac.TableTest do
  use ExUnit.Case, async: true

  alias LocalizePad.Almanac.Table

  # Each test names a dataset of its own, because the table is one table for
  # the whole node. Building one tells the test that is waiting to hear, so a
  # second build cannot pass unseen.
  defmodule Slow do
    @behaviour Table

    @impl Table
    def rows(locale_id) do
      send(LocalizePad.Almanac.TableTest.Slow, {:built, locale_id})
      Process.sleep(20)

      [{"one", 1}, {"two", 2}]
    end
  end

  defmodule Empty do
    @behaviour Table

    @impl Table
    def rows(_locale_id) do
      []
    end
  end

  test "readers who ask at once wait for one build" do
    Process.register(self(), Slow)

    answers =
      1..20
      |> Task.async_stream(
        fn _reader ->
          :ok = Table.ensure(Slow, :en)
          Table.lookup(Slow, :en, "two")
        end,
        max_concurrency: 20
      )
      |> Enum.to_list()

    assert Enum.all?(answers, &(&1 == {:ok, {:ok, 2}}))
    assert_received {:built, :en}
    refute_received {:built, :en}

    # One locale's rows say nothing about another's.
    assert Table.lookup(Slow, :de, "two") == :error
    assert Table.ensure(Slow, :de) == :ok
    assert_received {:built, :de}
    assert Table.lookup(Slow, :de, "two") == {:ok, 2}
  end

  test "a dataset with no rows is built, and answers for none" do
    assert Table.ensure(Empty, :en) == :ok
    assert Table.lookup(Empty, :en, "one") == :error
  end

  test "the owner is supervised by the application" do
    children = Supervisor.which_children(LocalizePad.Supervisor)

    assert {Table, owner, :worker, [Table]} = List.keyfind(children, Table, 0)
    assert owner == Process.whereis(Table)
    assert owner == :ets.info(Table, :owner)
  end
end
