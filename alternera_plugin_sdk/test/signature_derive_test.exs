defmodule Alternera.Plugin.SignatureDeriveTest do
  @moduledoc """
  `Signature.derive/3` says so when it cannot read settings, rather than
  deriving an empty signature without a word, and walks the fields of an
  object (a `:map` field with `fields:`) as it walks a list's items.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Alternera.Plugin.Signature

  @schema [%{key: "source", type: :map, role: :location}]
  @header %{"in" => "request_headers", "name" => "x-id"}

  test "a location that parses is a read, without a log" do
    log =
      capture_log(fn ->
        assert %Signature{reads: [%{at: ["source"]}]} =
                 Signature.derive(@schema, %{"source" => @header})
      end)

    assert log == ""
  end

  test "a location that does not parse is logged with its key" do
    log =
      capture_log(fn ->
        assert %Signature{reads: []} =
                 Signature.derive(@schema, %{"source" => %{"in" => "nowhere"}})
      end)

    assert log =~ "source"
    assert log =~ "unknown location"
  end

  test "settings with atom keys are logged" do
    log = capture_log(fn -> Signature.derive(@schema, %{source: @header}) end)
    assert log =~ "atom keys"
  end

  test "settings that are not a map are logged" do
    log =
      capture_log(fn ->
        assert %Signature{} = Signature.derive(@schema, [{"source", @header}])
      end)

    assert log =~ "not a map"
  end

  test "roles inside an object's fields are walked" do
    schema = [%{key: "retry", type: :map, fields: [%{key: "from", type: :map, role: :location}]}]

    assert %Signature{reads: [%{at: ["retry", "from"]}]} =
             Signature.derive(schema, %{"retry" => %{"from" => @header}})
  end
end
