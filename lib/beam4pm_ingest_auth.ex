defmodule BeamPM.IngestAuth do
  @moduledoc """
  Wrapper plug guarding the beam4pm network listeners.

      {Bandit, plug: {BeamPM.IngestAuth, router: BeamPM.OcelLogIngest}, ...}

  Token source: `config :beam4pm, :ingest_token`, else the
  `BEAM4PM_INGEST_TOKEN` environment variable (empty string = unset).

    * no token, loopback `:listen_ip` -> request passes to the router
    * no token, non-loopback `:listen_ip` -> `503` JSON `ingest_token_not_configured`
    * token set -> `Authorization: Bearer <token>` required, compared with
      `Plug.Crypto.secure_compare/2`; otherwise `401` JSON plus `www-authenticate`

  `assert_boot!/1` refuses application boot (ArgumentError) when the bind
  address is non-loopback and no token is configured.

  A shared secret is a stopgap. It does NOT close V2611-213: `BeamPM.A2ARouter`
  mounts `AshA2A.Protocol.Plug` without `Principal.require_caller`, so a holder
  of the token is not bound to a per-caller principal.

      iex> BeamPM.IngestAuth.loopback?({127, 1, 2, 3})
      true
      iex> BeamPM.IngestAuth.loopback?({0, 0, 0, 0, 0, 0, 0, 1})
      true
      iex> BeamPM.IngestAuth.loopback?({10, 0, 0, 1})
      false
  """
  @behaviour Plug
  import Plug.Conn

  @impl true
  def init(opts), do: Keyword.fetch!(opts, :router)

  @impl true
  def call(conn, router) do
    case authorize(conn) do
      :ok -> router.call(conn, router.init([]))
      {:error, status, body, extra} -> reject(conn, status, body, extra)
    end
  end

  @doc "Configured shared secret, or `nil`."
  @spec token() :: String.t() | nil
  def token do
    case Application.get_env(:beam4pm, :ingest_token) || System.get_env("BEAM4PM_INGEST_TOKEN") do
      t when is_binary(t) and t != "" -> t
      _ -> nil
    end
  end

  @doc "True for 127.0.0.0/8, `::1` and `::ffff:127.x.y.z`."
  @spec loopback?(:inet.ip_address()) :: boolean()
  def loopback?({127, _, _, _}), do: true
  def loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  def loopback?({0, 0, 0, 0, 0, 0xFFFF, hi, _lo}) when hi in 0x7F00..0x7FFF, do: true
  def loopback?(_), do: false

  @doc "Raises `ArgumentError` when `ip` is non-loopback and no token is configured."
  @spec assert_boot!(:inet.ip_address()) :: :ok
  def assert_boot!(ip) do
    if loopback?(ip) or token() != nil do
      :ok
    else
      raise ArgumentError,
            "non-loopback :beam4pm :listen_ip #{inspect(ip)} requires :ingest_token " <>
              "or BEAM4PM_INGEST_TOKEN"
    end
  end

  defp authorize(conn) do
    case token() do
      nil ->
        if loopback?(BeamPM.Application.listen_ip!()),
          do: :ok,
          else: {:error, 503, %{"error" => "ingest_token_not_configured"}, []}

      tok ->
        case get_req_header(conn, "authorization") do
          ["Bearer " <> given] ->
            if Plug.Crypto.secure_compare(given, tok),
              do: :ok,
              else: unauthorized()

          _ ->
            unauthorized()
        end
    end
  end

  defp unauthorized,
    do: {:error, 401, %{"error" => "unauthorized"}, [{"www-authenticate", "Bearer"}]}

  defp reject(conn, status, body, headers) do
    conn = Enum.reduce(headers, conn, fn {k, v}, c -> put_resp_header(c, k, v) end)

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, JSON.encode!(body))
    |> halt()
  end
end
