defmodule Alternera.Plugin.JsonOmitTest do
  @moduledoc "`JsonOmit`: nulls and empty objects and arrays left out of JSON terms."
  use ExUnit.Case, async: true

  alias Alternera.Plugin.JsonOmit
  alias Alternera.Plugin.JsonPath

  defp pruned(json, nulls, empty \\ nil) do
    {:ok, value} = JsonPath.decode(json)
    {:ok, omit} = JsonOmit.parse(nulls, empty)
    value |> JsonOmit.prune(omit) |> Jason.encode!()
  end

  @json ~s({"a":null,"b":[null,1],"c":{"d":null},"e":[]})

  test "nulls go where omit_nulls says" do
    assert pruned(@json, nil) == @json
    assert pruned(@json, "none") == @json
    assert pruned(@json, "objects") == ~s({"b":[null,1],"c":{},"e":[]})
    assert pruned(@json, "arrays") == ~s({"a":null,"b":[1],"c":{"d":null},"e":[]})
    assert pruned(@json, "all") == ~s({"b":[1],"c":{},"e":[]})
  end

  test "omit_empty drops what is empty once the nulls are gone, never the value itself" do
    assert pruned(@json, "all", true) == ~s({"b":[1]})
    assert pruned(~s({"error":{"type":null}}), "objects", true) == "{}"
  end

  test "an unusable setting is refused" do
    assert {:error, "omit_nulls must be" <> _} = JsonOmit.parse("some", nil)
    assert {:error, "omit_empty must be" <> _} = JsonOmit.parse(nil, "yes")
  end

  test "prune_frame keeps the objects on the way to the array" do
    {:ok, value} = JsonPath.decode(~s({"n":null,"data":{"m":null},"x":{}}))
    {:ok, omit} = JsonOmit.parse("all", true)

    assert value |> JsonOmit.prune_frame(["data", "items"], omit) |> Jason.encode!() ==
             ~s({"data":{}})
  end
end
