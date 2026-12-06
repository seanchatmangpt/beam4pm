defmodule L13CodecAtomsTest do
  use ExUnit.Case, async: true

  @base %{"evidence_id" => "e1", "subject_sha" => "s", "action_sha" => "a"}

  test "known atom value round-trips" do
    m = Map.put(@base, "observed_result", "ok")
    assert {:ok, rec} = BeamPM.Codec.from_map(:action_pin_evidence, m)
    assert rec.observed_result == :ok
    assert {:ok, ^rec} = BeamPM.Codec.decode(:action_pin_evidence, BeamPM.Codec.encode(rec))
  end

  test "hostile unknown atom string is rejected and never minted" do
    hostile = "l13_hostile_atom_" <> Integer.to_string(System.unique_integer([:positive]))
    m = Map.put(@base, "observed_result", hostile)

    assert {:error, {:unknown_atom, ^hostile}} = BeamPM.Codec.from_map(:action_pin_evidence, m)

    assert_raise ArgumentError, fn -> String.to_existing_atom(hostile) end
  end
end
