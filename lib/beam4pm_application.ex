defmodule BeamPM.Application do
  @moduledoc """
  Top-level OTP application for beam4pm's runtime.

  Starts `BeamPM.OcelIngest.Router` (`lib/beam4pm_ocel_ingest.ex`, generated
  by ggen_igniter from the admitted `bpmi:AdmittedIngestRoute` graph) behind
  a real Bandit HTTP listener -- beam4pm's own independent network-facing
  ingestion capability, network-independent of ex4pm. ex4pm itself is now a
  real transitive dependency (pulled via `{:ash_ex4pm, "~> 26.10"}`); its
  `Ex4pm.Evidence.Store` is the sink for AshEx4pm emission, while wasm
  hosting stays beam4pm's own (`config :ex4pm, wasm_host: false`).

  Not itself ggen-generated: per `docs/jira/v26.8.29/
  03-architecture-and-ggen-manufacturing.md`'s source authority policy,
  supervision-tree wiring is a manufacturing input (like `mix.exs`), never
  generated output.

  Also mounts the agent-facing A2A HTTP listener (`AshA2A.Protocol.Plug`/Bandit on its
  own port, at `/a2a`, in front of `BeamPM.A2AAgent`) ADDITIVELY, alongside
  the OCEL ingest listener above -- it does not replace or touch it. ex4pm
  26.10.1 removed the former `Ex4pm.Engine.Beam4pm` HTTP route-table client
  this listener was once contrasted against, so there is nothing to
  displace. `BeamPM.A2AAgent` itself is booted by `:ash_a2a`'s own Application
  callback (`config :ash_a2a, :agents, [BeamPM.A2AAgent]` in
  `config/config.exs`), not here -- starting its agent supervisor a
  second time in this tree would double-register the agent name and crash
  boot. See `BeamPM.A2AAgent`'s moduledoc for the curated-skill boundary.
  """
  use Application

  @impl true
  def start(_type, _args) do
    port = Application.get_env(:beam4pm, :ocel_ingest_port, 4210)
    a2a_port = Application.get_env(:beam4pm, :a2a_port, 4211)
    ocel_log_port = Application.get_env(:beam4pm, :ocel_log_ingest_port, 4212)

    ip = listen_ip!()
    :ok = BeamPM.IngestAuth.assert_boot!(ip)

    children =
      engine_supervisor() ++
        [
          {Bandit, plug: {BeamPM.IngestAuth, router: BeamPM.OcelIngest.Router}, port: port, ip: ip},
          {BeamPM.OcelLogStore, []},
          Supervisor.child_spec(
            {Bandit, plug: {BeamPM.IngestAuth, router: BeamPM.OcelLogIngest}, port: ocel_log_port, ip: ip},
            id: :ocel_log_bandit
          ),
          Supervisor.child_spec(
            {Bandit, plug: {BeamPM.IngestAuth, router: BeamPM.A2ARouter}, port: a2a_port, ip: ip},
            id: :a2a_bandit
          )
        ]

    result = Supervisor.start_link(children, strategy: :one_for_one, name: BeamPM.Supervisor)

    # BeamPM.Evidence (lib/beam4pm_evidence.ex) -- attaches the real
    # [:beam4pm, :engine, engine, op] telemetry family (every generated
    # engine facade op) to both the OCEL ingest bridge and the OTel span
    # bridge. Supervision-tree wiring is a manufacturing input per this
    # module's own doc comment; this call, not a new generated template, is
    # the right place for it.
    :ok = BeamPM.Evidence.attach_all()

    result
  end

  @doc """
  Resolves the listener bind address from `config :beam4pm, :listen_ip`.

  Defaults to loopback. Accepts an IP tuple or a string; anything else raises
  `ArgumentError` (typed boot refusal).

      iex> BeamPM.Application.parse_listen_ip!("0.0.0.0")
      {0, 0, 0, 0}
      iex> BeamPM.Application.parse_listen_ip!({127, 0, 0, 1})
      {127, 0, 0, 1}
  """
  @spec listen_ip!() :: :inet.ip_address()
  def listen_ip! do
    parse_listen_ip!(Application.get_env(:beam4pm, :listen_ip, {127, 0, 0, 1}))
  end

  @spec parse_listen_ip!(term()) :: :inet.ip_address()
  def parse_listen_ip!(ip) when is_binary(ip) do
    case :inet.parse_address(String.to_charlist(ip)) do
      {:ok, addr} -> addr
      {:error, _} -> raise ArgumentError, "invalid :beam4pm :listen_ip #{inspect(ip)}"
    end
  end

  def parse_listen_ip!(ip) when is_tuple(ip) do
    if valid_tuple?(ip),
      do: ip,
      else: raise(ArgumentError, "invalid :beam4pm :listen_ip #{inspect(ip)}")
  end

  def parse_listen_ip!(ip), do: raise(ArgumentError, "invalid :beam4pm :listen_ip #{inspect(ip)}")

  defp valid_tuple?({a, b, c, d}), do: Enum.all?([a, b, c, d], &(is_integer(&1) and &1 in 0..255))

  defp valid_tuple?({a, b, c, d, e, f, g, h}),
    do: Enum.all?([a, b, c, d, e, f, g, h], &(is_integer(&1) and &1 in 0..65_535))

  defp valid_tuple?(_), do: false

  # The graphlaw and ferroplan wasm engines run under their own supervisor
  # (permanent children, generous restart intensity so a killed engine is
  # rebuilt without taking the listeners down). Only engines whose artifact
  # exists (and, for graphlaw, whose sha256 pin verifies) are started: see
  # BeamPM.GraphlawAdmission.engine_children/0. With no engine artifact the
  # tree boots without them and admission calls fail closed.
  defp engine_supervisor do
    case BeamPM.GraphlawAdmission.engine_children() do
      [] ->
        []

      engines ->
        [
          %{
            id: BeamPM.EngineSupervisor,
            type: :supervisor,
            start:
              {Supervisor, :start_link,
               [engines, [strategy: :one_for_one, max_restarts: 100, max_seconds: 5, name: BeamPM.EngineSupervisor]]}
          }
        ]
    end
  end
end
