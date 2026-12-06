defmodule BeamPM.ListenerBindTest do
  use ExUnit.Case, async: false

  doctest BeamPM.Application

  alias BeamPM.Application, as: App

  setup do
    {:ok, _} = Application.ensure_all_started(:inets)

    {:ok, pid} =
      start_supervised(
        {Bandit, plug: BeamPM.OcelIngest.Router, port: 0, ip: App.listen_ip!(), startup_log: false}
      )

    {:ok, {ip, port}} = ThousandIsland.listener_info(pid)
    {:ok, ip: ip, port: port}
  end

  defp post(port, path, body) do
    {:ok, {{_, status, _}, _h, resp}} =
      :httpc.request(
        :post,
        {~c"http://127.0.0.1:#{port}#{path}", [], ~c"application/json", body},
        [],
        body_format: :binary
      )

    {status, JSON.decode!(resp)}
  end

  test "default listen ip is loopback and the listener binds it", %{ip: ip} do
    assert App.listen_ip!() == {127, 0, 0, 1}
    assert ip == {127, 0, 0, 1}
  end

  test "parse_listen_ip! accepts strings and tuples, refuses invalid" do
    assert App.parse_listen_ip!("::1") == {0, 0, 0, 0, 0, 0, 0, 1}
    assert App.parse_listen_ip!("10.1.2.3") == {10, 1, 2, 3}
    assert_raise ArgumentError, fn -> App.parse_listen_ip!("not-an-ip") end
    assert_raise ArgumentError, fn -> App.parse_listen_ip!({300, 0, 0, 1}) end
    assert_raise ArgumentError, fn -> App.parse_listen_ip!(:loopback) end
  end

  test "event batch over 10_000 entries is refused 413 over real HTTP", %{port: port} do
    body = JSON.encode!(%{"events" => List.duplicate(%{}, 10_001)})
    assert {413, %{"ok" => false, "error" => "batch_too_large", "max" => 10_000}} =
             post(port, "/ocel/events", body)
  end

  test "object batch over 10_000 entries is refused 413", %{port: port} do
    body = JSON.encode!(%{"objects" => List.duplicate(%{}, 10_001)})
    assert {413, %{"error" => "batch_too_large"}} = post(port, "/ocel/objects", body)
  end

  test "batch within the cap still reaches typed 422 validation", %{port: port} do
    body = JSON.encode!(%{"events" => [%{}]})
    assert {422, %{"ok" => false}} = post(port, "/ocel/events", body)
  end

  test "OcelLogStore ids are 16-char url-safe random, not time-derived" do
    id1 = BeamPM.OcelLogStore.put(%{"events" => []})
    id2 = BeamPM.OcelLogStore.put(%{"events" => []})
    assert id1 != id2
    assert id1 =~ ~r/\A[A-Za-z0-9_-]{16}\z/
    assert {:ok, _} = BeamPM.OcelLogStore.get(id1)
  end
end
