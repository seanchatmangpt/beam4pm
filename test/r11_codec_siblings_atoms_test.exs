defmodule BeamPM.R11CodecSiblingsAtomsTest do
  use ExUnit.Case, async: true

  # R11: the sibling codecs must never mint atoms from external input.
  # No sibling record currently has an :atom-kind field, so convert_in(:atom, _)
  # is unreachable through from_map/2; the laws below pin (a) round-trips,
  # (b) hostile strings in any field never enter the atom table, and
  # (c) the source carries no String.to_atom/1 call.

  @hostile "r11_never_existing_atom_9f3c1a7e_ai"
  @hostile_mcp "r11_never_existing_atom_9f3c1a7e_mcp"

  defp assert_not_an_atom(s) do
    assert_raise ArgumentError, fn -> String.to_existing_atom(s) end
  end

  test "ai contracts codec: round-trip and hostile value mints no atom" do
    m = %{
      "decision_id" => "d1",
      "subject_id" => "s1",
      "principal_id" => "p1",
      "verdict" => @hostile,
      "typed_reason" => "r",
      "policy_id" => "pol",
      "policy_version" => "1",
      "decided_at" => "2026-01-01T00:00:00Z"
    }

    assert {:ok, rec} = BeamPM.AI.Contracts.Codec.from_map(:admission_decision, m)
    assert rec.verdict == @hostile
    assert BeamPM.AI.Contracts.Codec.to_map(rec) == m

    assert {:ok, ^rec} =
             BeamPM.AI.Contracts.Codec.decode(
               :admission_decision,
               BeamPM.AI.Contracts.Codec.encode(rec)
             )

    assert_not_an_atom(@hostile)
  end

  test "mcp contracts codec: round-trip and hostile value mints no atom" do
    m = %{"uri" => @hostile_mcp, "name" => "n"}

    assert {:ok, rec} = BeamPM.MCP.Contracts.Codec.from_map(:mcp_resource, m)
    assert rec.uri == @hostile_mcp
    assert BeamPM.MCP.Contracts.Codec.to_map(rec) == m

    assert {:ok, ^rec} =
             BeamPM.MCP.Contracts.Codec.decode(
               :mcp_resource,
               BeamPM.MCP.Contracts.Codec.encode(rec)
             )

    assert_not_an_atom(@hostile_mcp)
  end

  test "sibling codec sources carry no String.to_atom call" do
    for f <- ["beam4pm_ai_contracts_codec.ex", "beam4pm_mcp_contracts_codec.ex", "beam4pm_codec.ex"] do
      src = File.read!(Path.join([__DIR__, "..", "lib", f]))
      refute src =~ ~r/String\.to_atom\(/, "#{f} still calls String.to_atom/1"
      assert src =~ "String.to_existing_atom(v)"
      assert src =~ "{:error, {:unknown_atom, v}}"
    end
  end
end
