defmodule BeamPM.IngestAuthTest do
  @moduledoc """
  Real Bandit listeners (port 0) wrapped by `BeamPM.IngestAuth`, driven over
  `:httpc`. Env is global, so `async: false`; every key touched is restored.
  """
  use ExUnit.Case, async: false

  alias BeamPM.IngestAuth

  doctest BeamPM.IngestAuth

  setup do
    {:ok, _} = Application.ensure_all_started(:inets)
    keys = [:ingest_token, :listen_ip]
    saved = for k <- keys, do: {k, Application.fetch_env(:beam4pm, k)}
    saved_sys = System.get_env("BEAM4PM_INGEST_TOKEN")
    System.delete_env("BEAM4PM_INGEST_TOKEN")
    Application.delete_env(:beam4pm, :ingest_token)

    on_exit(fn ->
      for {k, v} <- saved do
        case v do
          {:ok, val} -> Application.put_env(:beam4pm, k, val)
          :error -> Application.delete_env(:beam4pm, k)
        end
      end

      if saved_sys,
        do: System.put_env("BEAM4PM_INGEST_TOKEN", saved_sys),
        else: System.delete_env("BEAM4PM_INGEST_TOKEN")
    end)

    pid =
      start_supervised!(
        {Bandit, plug: {IngestAuth, router: BeamPM.OcelLogIngest}, port: 0, ip: {127, 0, 0, 1}}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(pid)
    {:ok, port: port}
  end

  defp get(port, headers \\ []) do
    url = ~c"http://127.0.0.1:#{port}/api/ocel/logs"
    hdrs = for {k, v} <- headers, do: {String.to_charlist(k), String.to_charlist(v)}
    {:ok, {{_, status, _}, resp_headers, body}} = :httpc.request(:get, {url, hdrs}, [], [])
    {status, Map.new(resp_headers, fn {k, v} -> {to_string(k), to_string(v)} end), to_string(body)}
  end

  test "no token + loopback listen_ip passes", %{port: port} do
    assert {200, _, _} = get(port)
  end

  test "no token + non-loopback listen_ip -> 503 ingest_token_not_configured", %{port: port} do
    Application.put_env(:beam4pm, :listen_ip, {0, 0, 0, 0})
    {status, _, body} = get(port)
    assert status == 503
    assert JSON.decode!(body)["error"] == "ingest_token_not_configured"
  end

  test "token set: missing/wrong bearer -> 401 + www-authenticate; right bearer passes", %{port: port} do
    Application.put_env(:beam4pm, :ingest_token, "s3cret")

    {status, headers, body} = get(port)
    assert status == 401
    assert headers["www-authenticate"] =~ "Bearer"
    assert JSON.decode!(body)["error"] == "unauthorized"

    assert {401, _, _} = get(port, [{"authorization", "Bearer wrong"}])
    assert {200, _, _} = get(port, [{"authorization", "Bearer s3cret"}])
  end

  test "token from BEAM4PM_INGEST_TOKEN env var is enforced", %{port: port} do
    System.put_env("BEAM4PM_INGEST_TOKEN", "envtok")
    assert {401, _, _} = get(port)
    assert {200, _, _} = get(port, [{"authorization", "Bearer envtok"}])
  end

  test "loopback?/1 cases" do
    assert IngestAuth.loopback?({127, 0, 0, 1})
    assert IngestAuth.loopback?({127, 200, 3, 4})
    assert IngestAuth.loopback?({0, 0, 0, 0, 0, 0, 0, 1})
    assert IngestAuth.loopback?({0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 1})
    refute IngestAuth.loopback?({0, 0, 0, 0})
    refute IngestAuth.loopback?({128, 0, 0, 1})
    refute IngestAuth.loopback?({0, 0, 0, 0, 0, 0xFFFF, 0x0A00, 1})
    refute IngestAuth.loopback?({0, 0, 0, 0, 0, 0, 0, 2})
  end

  test "assert_boot!/1 refuses non-loopback without token, allows with token or loopback" do
    assert :ok = IngestAuth.assert_boot!({127, 0, 0, 1})
    assert_raise ArgumentError, fn -> IngestAuth.assert_boot!({0, 0, 0, 0}) end
    Application.put_env(:beam4pm, :ingest_token, "t")
    assert :ok = IngestAuth.assert_boot!({0, 0, 0, 0})
  end
end
