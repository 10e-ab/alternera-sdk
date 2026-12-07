defmodule Alternera.Plugin.LocationHelpersTest do
  @moduledoc "`Location`'s constructors, `schema_field/3`'s options, and a hand-built body location."
  use ExUnit.Case, async: true

  alias Alternera.Plugin.Location

  @view %{Location.empty_view() | request_body: ~s({"a":1})}

  test "a hand-built body location without path: reads the whole body" do
    assert Location.read(%{in: :request_body}, @view) == {:ok, ~s({"a":1})}
  end

  test "own_body_at/2 builds the step's own body location" do
    assert Location.own_body_at(:request) == %{in: :request_body, path: nil}
    assert Location.own_body_at(:response, ["a"]) == %{in: :response_body, path: ["a"]}
    assert Location.own_body_at(:answer) == %{in: :response_body, path: nil}
    assert Location.read(Location.own_body_at(:request, ["a"]), @view) == {:ok, 1}
  end

  test "variable/2 builds a variable location as parse/1 does" do
    assert {:ok, Location.variable("x")} == Location.parse(%{"in" => "vars", "name" => "x"})

    assert {:ok, Location.variable("x", ["a", "b"])} ==
             Location.parse(%{"in" => "vars", "name" => "x", "path" => "a.b"})
  end

  test "schema_field/3 takes role: and required: options" do
    assert %{key: "to", role: :target, required: false} =
             Location.schema_field("to", "Where.", role: :target, required: false)

    assert %{role: :location, required: true} =
             Location.schema_field("from", "From.", role: :location)

    refute Map.has_key?(Location.schema_field("from", "From."), :role)
    assert %{required: false} = Location.schema_field("from", "From.", false)

    assert_raise ArgumentError, fn -> Location.schema_field("x", "X.", role: :template) end
  end
end
