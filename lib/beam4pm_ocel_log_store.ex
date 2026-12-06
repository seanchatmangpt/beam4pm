defmodule BeamPM.OcelLogStore do
  @moduledoc """
  ETS-backed persistence for whole OCEL 2.0 logs accepted by
  `POST /api/ocel/ingest` (`BeamPM.OcelLogIngest`). One row per accepted
  log: `{log_id, log_map}` where `log_map` is the validated wire map
  (events/eventTypes/objectTypes/objects).

  Hand-authored (supervision/ETS wiring, same manufacturing-input class as
  `beam4pm_application.ex`). Owns a named protected ETS table: writes
  serialize through the owner GenServer (unique ids, oldest-first eviction
  past `max_logs/0`); readers hit the table directly. Rows are
  `{log_id, log_map, seq, event_count}`.

  The table is owned by the GenServer process, so its contents are lost
  whenever the GenServer restarts.
  """

  use GenServer

  @table :beam4pm_ocel_logs
  @server __MODULE__
  @max_logs 1000

  def start_link(opts) do
    GenServer.start_link(__MODULE__, :ok, Keyword.put_new(opts, :name, @server))
  end

  @doc "Persist a validated log. Returns the assigned log_id."
  @spec put(map()) :: String.t()
  def put(log_map) when is_map(log_map) do
    GenServer.call(@server, {:put, log_map})
  end

  @doc "Maximum number of retained logs; oldest are evicted first."
  @spec max_logs() :: pos_integer()
  def max_logs, do: @max_logs

  @doc "Fetch a previously persisted log by id."
  @spec get(String.t()) :: {:ok, map()} | :error
  def get(log_id) when is_binary(log_id) do
    case :ets.lookup(@table, log_id) do
      [{^log_id, log_map, _seq, _n}] -> {:ok, log_map}
      [] -> :error
    end
  end

  @doc "List all stored logs as %{log_id => event_count} (query surface for /api/ocel/logs)."
  @spec list() :: %{String.t() => non_neg_integer()}
  def list do
    :ets.foldl(fn {log_id, _log_map, _seq, n}, acc -> Map.put(acc, log_id, n) end, %{}, @table)
  end

  @doc "Count of accepted logs (test isolation aid)."
  @spec count() :: non_neg_integer()
  def count do
    case :ets.info(@table, :size) do
      :undefined -> 0
      n -> n
    end
  end

  @impl true
  def init(:ok) do
    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])
    {:ok, %{}}
  end

  @impl true
  def handle_call({:put, log_map}, _from, state) do
    seq = System.unique_integer([:positive, :monotonic])
    log_id = :crypto.strong_rand_bytes(12) |> Base.url_encode64(padding: false)
    n = log_map |> Map.get("events", []) |> length()
    :ets.insert(@table, {log_id, log_map, seq, n})
    evict_oldest()
    {:reply, log_id, state}
  end

  defp evict_oldest do
    if :ets.info(@table, :size) > @max_logs do
      {oldest_id, _} =
        :ets.foldl(
          fn
            {id, _m, seq, _n}, {_, best} = acc -> if seq < best, do: {id, seq}, else: acc
          end,
          {nil, :infinity},
          @table
        )

      :ets.delete(@table, oldest_id)
      evict_oldest()
    end
  end
end
