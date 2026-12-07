defmodule Alternera.Plugin.TargetsExtrasTest do
  @moduledoc "`CallAdapter.extras/2` says so when a step's To rows do not parse."
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Alternera.Plugin.CallAdapter
  alias Alternera.Plugin.Targets

  defmodule Router do
    use Alternera.Plugin, id: "test_router", name: "Router", description: "Routes."

    @impl Alternera.Plugin
    def init(settings), do: {:ok, settings}
    @impl Alternera.Plugin
    def call(_inputs, _opts, _context), do: {:ok, []}
    @impl Alternera.Plugin
    def editor, do: nil
    @impl Alternera.Plugin
    def describe(_settings), do: "routes"
    @impl Alternera.Plugin
    def settings_schema, do: [Targets.schema_field(outputs())]

    @impl Alternera.Plugin
    def outputs,
      do: [
        %{
          name: "value",
          label: "Value",
          description: "The value.",
          kind: :value,
          keyed?: false,
          default?: true
        }
      ]
  end

  @row %{"output" => "value", "to" => %{"in" => "vars", "name" => "out"}}

  test "rows that parse route, without a log" do
    log =
      capture_log(fn ->
        assert %{targets: [%{output: "value"}]} =
                 CallAdapter.extras(Router, %{"targets" => [@row]})
      end)

    assert log == ""
  end

  test "rows that do not parse route nothing, with a warning" do
    log =
      capture_log(fn ->
        assert %{targets: []} =
                 CallAdapter.extras(Router, %{"targets" => [%{@row | "output" => "nope"}]})
      end)

    assert log =~ "To rows do not parse"
  end
end
