defmodule BeamPM.OcelLogStoreTest do
  use ExUnit.Case, async: false

  alias BeamPM.OcelLogStore

  test "puts in the same instant get distinct ids" do
    ids = for _ <- 1..50, do: OcelLogStore.put(%{"events" => []})
    assert length(Enum.uniq(ids)) == 50
  end

  test "count is a non-negative integer while the store is running" do
    assert is_integer(OcelLogStore.count())
    assert OcelLogStore.count() >= 0
  end

  test "list reports event_count recorded at put time" do
    id = OcelLogStore.put(%{"events" => [%{}, %{}, %{}]})
    assert OcelLogStore.list()[id] == 3
  end

  test "more than max_logs puts keep size at max_logs, evicting oldest first" do
    first = OcelLogStore.put(%{"events" => []})
    for _ <- 1..(OcelLogStore.max_logs() + 5), do: OcelLogStore.put(%{"events" => []})
    assert OcelLogStore.count() == OcelLogStore.max_logs()
    assert OcelLogStore.get(first) == :error
  end
end
