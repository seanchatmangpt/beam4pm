defmodule BeamPM.OcelLogIngest do
  @moduledoc """
  `POST /api/ocel/ingest` -- whole-log OCEL 2.0 ingestion endpoint, shaped
  on the wasm4pm-compat `WasmOcelLogSchema` (zod) wire keys:

      {
        "events":       [{id, type, time, attributes?, relationships?}],
        "objectTypes":  [{name, attributes?}],
        "eventTypes":   [{name, attributes?}],
        "objects":      [{id, type, attributes?}]
      }

  Each event carries `id`/`type` and a `time` in one of two lawful forms
  (dual-form law): a number (epoch seconds/millis, legacy wasm4pm-compat
  form) or an ISO8601 UTC string parseable by `DateTime.from_iso8601`
  (the `BeamPM.Types.OcelEvent.event_time` struct law, and the form repop
  exports). Any other value -- including a non-parseable string -- is
  refused fail-closed with `422`. Events may also carry `relationships`
  (`{objectId, qualifier}`), per WasmOcelEventSchema.
  Accepted logs are persisted whole (ETS via `BeamPM.OcelLogStore`) and the
  endpoint returns `201 {"accepted": N, "log_id": id}`. A malformed log is
  refused fail-closed with `422` and a per-item error list -- nothing is
  persisted on any validation failure.

  Hand-authored (HTTP-mount wiring, same manufacturing-input class as
  `beam4pm_application.ex`). Complements, never replaces, the generated
  `BeamPM.OcelIngest.Router` (`/ocel/events`, `/ocel/objects` on port
  4210): this router serves a distinct mount (`/api/ocel/ingest`).
  """

  use Plug.Router
  alias BeamPM.OcelLogStore

  plug(Plug.Parsers, parsers: [:json], json_decoder: JSON, length: 8_000_000, pass: ["application/json"])
  plug(:fetch_query_params)
  plug(:match)
  plug(:dispatch)

  post("/api/ocel/ingest") do
    case validate_log(conn.body_params) do
      {:ok, log} ->
        log_id = OcelLogStore.put(log)

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(
          201,
          JSON.encode!(%{"accepted" => length(log["events"]), "log_id" => log_id})
        )

      {:too_many, key, max} ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(
          413,
          JSON.encode!(%{"accepted" => 0, "errors" => ["#{key}:too_many"], "max" => max})
        )

      {:error, errors} ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(422, JSON.encode!(%{"accepted" => 0, "errors" => errors}))
    end
  end

  get("/api/ocel/logs") do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(200, JSON.encode!(OcelLogStore.list()))
  end

  get("/api/ocel/logs/:id") do
    case OcelLogStore.get(id) do
      {:ok, log} ->
        body =
          if conn.params["format"] == "wasm4pm" do
            to_wasm4pm(log)
          else
            log
          end

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, JSON.encode!(body))

      :error ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(404, JSON.encode!(%{"error" => "log_not_found", "log_id" => id}))
    end
  end

  match(_) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(404, JSON.encode!(%{"error" => "route_not_admitted"}))
  end

  # -- wasm4pm adapter view ---------------------------------------------------
  # Reshapes a stored log into the wasm4pm-internal OcelLog format consumed by
  # `wpm trace conform` (wasm4pm packages/contracts/src/erlang-bridge.ts,
  # OcelLogSchema): ocel_version / ocel_global_log / ocel_events /
  # ocel_objects. Stored events carry {id,type,time,relationships}; the adapter
  # maps type->activity, time->timestamp (string), relationships->objects with
  # type resolved from the stored objects list, and emits plain attribute maps.
  defp to_wasm4pm(log) do
    object_types =
      log["objects"]
      |> Map.new(fn o -> {o["id"], o["type"]} end)

    %{
      "ocel_version" => "2.0",
      "ocel_global_log" => %{"ocel_attribute_names" => []},
      "ocel_events" =>
        Enum.map(log["events"], fn e ->
          %{
            "event_id" => e["id"],
            "activity" => e["type"],
            "timestamp" => timestamp_string(e["time"]),
            "objects" =>
              e
              |> Map.get("relationships", [])
              |> Enum.map(fn rel ->
                %{"id" => rel["objectId"], "type" => Map.get(object_types, rel["objectId"], "")}
              end),
            "attributes" => event_attributes(e)
          }
        end),
      "ocel_objects" =>
        Enum.map(log["objects"], fn o ->
          %{"id" => o["id"], "type" => o["type"], "attributes" => %{}}
        end)
    }
  end

  defp event_attributes(%{"attributes" => attrs}) when is_list(attrs),
    do: Map.new(attrs, fn a -> {a["name"], a["value"]} end)

  defp event_attributes(_), do: %{}

  defp timestamp_string(t) when is_integer(t), do: Integer.to_string(t)
  defp timestamp_string(t) when is_float(t), do: :erlang.float_to_binary(t, decimals: 3)
  defp timestamp_string(t) when is_number(t), do: to_string(t)
  # ISO8601 string times pass through verbatim (already the stored form).
  defp timestamp_string(t) when is_binary(t), do: t

  # -- Validation (fail-closed: first error list wins, nothing persisted) ----

  @required_log_keys ["events", "objectTypes", "eventTypes", "objects"]

  defp validate_log(%{} = body) do
    missing = for k <- @required_log_keys, not Map.has_key?(body, k), do: "missing_key:#{k}"

    max = Application.get_env(:beam4pm, :ocel_log_max_events, 50_000)

    over =
      Enum.find(["events", "objects"], fn k ->
        is_list(body[k]) and length(body[k]) > max
      end)

    cond do
      missing != [] ->
        {:error, missing}

      over != nil ->
        {:too_many, over, max}

      true ->
        with :ok <- validate_list(body, "eventTypes"),
             :ok <- validate_list(body, "objectTypes"),
             :ok <- validate_list(body, "objects"),
             :ok <- validate_list(body, "events") do
          {:ok, body}
        end
    end
  end

  defp validate_log(_), do: {:error, ["expected a JSON object OCEL 2.0 log"]}

  defp validate_list(body, "eventTypes"),
    do: validate_items(body["eventTypes"], &validate_event_type/1, "eventTypes")

  defp validate_list(body, "objectTypes"),
    do: validate_items(body["objectTypes"], &validate_object_type/1, "objectTypes")

  defp validate_list(body, "objects"),
    do: validate_items(body["objects"], &validate_object/1, "objects")

  defp validate_list(body, "events"),
    do: validate_items(body["events"], &validate_event/1, "events")

  defp validate_items(items, validator, key) when is_list(items) do
    errors =
      items
      |> Enum.with_index()
      |> Enum.flat_map(fn {item, i} -> validator.(item) |> with_index(key, i) end)

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp validate_items(_, _, key), do: {:error, ["#{key}:expected_array"]}

  defp with_index(:ok, _, _), do: []
  defp with_index(errors, key, i) when is_list(errors), do: Enum.map(errors, &"#{key}[#{i}]:#{&1}")

  # events: id/type/time required, time a number, relationships each
  # {objectId, qualifier} strings (wasm4pm-compat OcelRelationshipSchema).
  defp validate_event(%{} = e) do
    errors =
      for {k, pred} <- [
            {"id", &is_binary/1},
            {"type", &is_binary/1},
            {"time", &valid_time?/1}
          ],
          # explicit predicate, never truthiness: absent key, JSON null and ""
          # are errors (a falsy filter value would skip the item, fail-open)
          invalid_value?(Map.get(e, k, :__missing__), pred),
          into: [],
          do: "missing_or_invalid:#{k}"

    errors =
      errors ++
        case Map.get(e, "relationships") do
          nil -> []
          rels when is_list(rels) -> Enum.flat_map(rels, &validate_relationship/1)
          _ -> ["missing_or_invalid:relationships"]
        end

    errors
  end

  defp validate_event(_), do: ["not_an_object"]

  # Always returns a strict boolean: absent key, JSON null and "" are errors.
  defp invalid_value?(v, _pred) when v == :__missing__ or is_nil(v) or v == "", do: true
  defp invalid_value?(v, pred), do: not pred.(v)

  # Dual-form event `time` law: numeric epoch (legacy wasm4pm-compat form)
  # or ISO8601 UTC string (the `BeamPM.Types.OcelEvent.event_time` struct
  # law, and the form repop exports). Strings must parse via
  # DateTime.from_iso8601; non-parseable strings are refused fail-closed.
  defp valid_time?(t) when is_number(t), do: true
  defp valid_time?(t) when is_binary(t) do
    case DateTime.from_iso8601(t) do
      {:ok, _datetime, _offset} -> true
      {:error, _} -> false
    end
  end
  defp valid_time?(_), do: false

  defp validate_relationship(%{"objectId" => oid, "qualifier" => q})
       when is_binary(oid) and is_binary(q),
       do: []

  defp validate_relationship(_), do: ["invalid_relationship"]

  # objects: id/type required strings.
  defp validate_object(%{"id" => id, "type" => t}) when is_binary(id) and is_binary(t),
    do: []

  defp validate_object(_), do: ["missing_or_invalid:id_or_type"]

  # eventTypes/objectTypes: name required string.
  defp validate_event_type(%{"name" => n}) when is_binary(n), do: []
  defp validate_event_type(_), do: ["missing_or_invalid:name"]

  defp validate_object_type(%{"name" => n}) when is_binary(n), do: []
  defp validate_object_type(_), do: ["missing_or_invalid:name"]
end
