defmodule Alternera.Plugin.Editor.DefaultTest do
  @moduledoc "`use Alternera.Plugin.Editor`, keyed errors and `Alternera.Plugin.Editor.Default`."
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Alternera.Plugin.Editor.Default
  alias Alternera.Plugin.Editor.LocationPicker
  alias Alternera.Plugin.Editor.RowErrors
  alias Alternera.Plugin.SettingError

  defmodule Gate do
    use Alternera.Plugin,
      id: "editor-gate",
      name: "Gate",
      description: "A gate.",
      directional: true,
      settings: :cast

    alias Alternera.Plugin.Location

    @impl true
    def settings_schema do
      [
        %{
          key: "name",
          type: :string,
          required: true,
          configurable: false,
          max_length: 20,
          description: "The gate's name."
        },
        %{key: "calls", type: :integer, required: false, range: {1, 100}, description: "Calls."},
        %{key: "ratio", type: :number, required: false, description: "A ratio."},
        %{
          key: "mode",
          type: :enum,
          required: false,
          values: ["queue", "reject"],
          default: "queue",
          description: "Mode."
        },
        %{key: "strict", type: :boolean, required: false, description: "Strict."},
        Location.schema_field("source", "Where it reads.", required: false, role: :location),
        %{
          key: "limits",
          type: :map,
          required: false,
          description: "Limits.",
          fields: [
            %{key: "max", type: :integer, required: false, range: {1, 9}, description: "Max."}
          ]
        }
      ]
    end

    @impl true
    def settings_opts(cast), do: {:ok, cast.values}

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def describe(_settings), do: "gate"
  end

  defmodule Guarded do
    use Alternera.Plugin.Editor

    @impl true
    def render(assigns), do: ~H"<div id={@id}></div>"

    @impl true
    def handle_event("known", _params, socket),
      do: {:noreply, Phoenix.Component.assign(socket, :hit, true)}
  end

  defp socket(assigns) do
    %Phoenix.LiveView.Socket{assigns: Map.merge(%{__changed__: %{}}, assigns)}
  end

  describe "use Alternera.Plugin.Editor" do
    test "update/2 fills the defaults and keeps the prefix" do
      {:ok, socket} = Guarded.update(%{id: "e", prefix: "p", settings: %{"a" => 1}}, socket(%{}))

      assert %{read_only: false, errors: [], setting_errors: [], shared_names: []} =
               socket.assigns

      {:ok, socket} = Guarded.update(%{prefix: nil, settings: %{}}, socket)
      assert socket.assigns.prefix == "p"
    end

    test "a bare import brings none of the base's functions" do
      assert [{_module, _binary}] =
               Code.compile_string("""
               defmodule Alternera.Plugin.Editor.DefaultTest.BareImport do
                 use Phoenix.LiveComponent
                 import Alternera.Plugin.Editor

                 def render(assigns), do: ~H"<div></div>"
                 def handle_event("x", _params, socket), do: {:noreply, put_settings(socket, put_text(%{}, "a", "b"))}
                 defp put_settings(socket, _settings), do: socket
                 defp update_props(socket, _assigns), do: socket
                 def update(assigns, socket), do: {:ok, update_props(assign(socket, assigns), %{})}
               end
               """)
    end

    test "refuses every event while read only, ignores an unknown one" do
      assert capture_log(fn ->
               assert {:noreply, socket} =
                        Guarded.handle_event("known", %{}, socket(%{read_only: true}))

               refute Map.has_key?(socket.assigns, :hit)
             end) =~ "read only"

      assert {:noreply, %{assigns: %{hit: true}}} =
               Guarded.handle_event("known", %{}, socket(%{read_only: false}))

      assert capture_log(fn ->
               assert {:noreply, _socket} =
                        Guarded.handle_event("unknown", %{}, socket(%{read_only: false}))
             end) =~ "unknown event"
    end
  end

  describe "keyed errors" do
    test "RowErrors.split_keyed/6 groups by row, and falls back to the words" do
      errors = [
        %SettingError{
          key: ["targets", 1, "to"],
          rule: :location,
          message: "to: a request step cannot write it"
        },
        %SettingError{key: ["targets", 5], rule: :targets, message: "names no output"},
        %SettingError{key: [], rule: :plugin, message: "something else"}
      ]

      assert {%{1 => "A request step cannot write it"},
              ["To row 6: names no output", "something else"]} =
               RowErrors.split_keyed(errors, ["ignored"], "targets", "To row", 2)

      assert {%{0 => "Bad"}, []} =
               RowErrors.split_keyed([], ["To row 1: bad"], "targets", "To row", 2)
    end

    test "LocationPicker.error_for/4 finds the picker's error by key, else by words" do
      keyed = [
        %SettingError{
          key: ["source"],
          role: :location,
          rule: :location,
          message: "source: no such kind"
        }
      ]

      assert LocationPicker.error_for([], "source", keyed, ["source"]) == "No such kind"

      assert LocationPicker.error_for(["Transform source: bad"], "source", [], ["source"]) ==
               "Transform source: bad"
    end
  end

  describe "Alternera.Plugin.Editor.Default" do
    defp assigns(extra) do
      Map.merge(
        %{
          id: "ed",
          prefix: "s1",
          node_key: "k",
          settings: %{"direction" => "request"},
          errors: [],
          plugin_module: Gate,
          notify: nil
        },
        extra
      )
    end

    test "draws each field, with its error by key" do
      html =
        render_component(
          Default,
          assigns(%{
            settings: %{"direction" => "request", "calls" => 0},
            setting_errors: [
              %SettingError{
                key: ["calls"],
                rule: :range,
                message: "calls must be a whole number from 1 to 100"
              }
            ]
          })
        )

      assert html =~ ~s(name="s1-f[name]")
      assert html =~ ~s(name="s1-f[mode]")
      assert html =~ ~s(name="s1-f[limits][max]")
      assert html =~ "s1-loc-source-in"
      assert html =~ "Calls must be a whole number from 1 to 100"
      assert html =~ "Default (queue)"
    end

    test "finds keyed errors itself while the save refused and the host keyed none" do
      html =
        render_component(
          Default,
          assigns(%{
            settings: %{"direction" => "request", "name" => "a", "calls" => 0},
            errors: ["calls must be a whole number from 1 to 100"]
          })
        )

      assert html =~ ~s(id="s1-f-calls-error")
    end

    test "an error no key covers still shows, beside the keyed ones" do
      settings = %{"direction" => "request", "name" => "a", "calls" => 0}

      html =
        render_component(
          Default,
          assigns(%{
            settings: settings,
            errors: ["calls must be a whole number from 1 to 100", "on_refusal must be fail"],
            setting_errors: Alternera.Plugin.Settings.errors(Gate, settings)
          })
        )

      assert html =~ "on_refusal must be fail"
      refute html =~ "calls must be a whole number from 1 to 100</li>"
    end

    test "a required enum without a default offers a blank choice while unset" do
      field = %{key: "m", type: :enum, values: ["a", "b"], required: true, description: "M."}

      html =
        render_component(&Default.field/1,
          field: field,
          path: ["m"],
          settings: %{},
          prefix: "p",
          target: nil
        )

      assert html =~ "Choose…"
    end

    test "without a plugin module it says so" do
      assert render_component(Default, assigns(%{plugin_module: nil})) =~ "No settings to draw"
    end

    test "changed/3 stores each type, and drops a blank or a default" do
      schema = Gate.settings_schema()

      change = fn settings, path, value ->
        params =
          put_in(
            %{"_target" => ["s1-f" | path]},
            [Access.key("s1-f", %{}) | Enum.map(path, &Access.key(&1, %{}))],
            value
          )

        {:ok, settings} = Default.changed(params, "s1", settings, schema)
        settings
      end

      assert change.(%{}, ["calls"], " 5") == %{"calls" => 5}
      assert change.(%{}, ["calls"], "5x") == %{"calls" => "5x"}
      assert change.(%{"calls" => 5}, ["calls"], "") == %{}
      assert change.(%{}, ["ratio"], "0.5") == %{"ratio" => 0.5}
      assert change.(%{}, ["mode"], "reject") == %{"mode" => "reject"}
      assert change.(%{"mode" => "reject"}, ["mode"], "queue") == %{}
      assert change.(%{}, ["strict"], "true") == %{"strict" => true}
      assert change.(%{"strict" => true}, ["strict"], "false") == %{}
      assert change.(%{}, ["name"], "  g ") == %{"name" => "g"}
      assert change.(%{}, ["limits", "max"], "3") == %{"limits" => %{"max" => 3}}
      assert change.(%{"limits" => %{"max" => 3}}, ["limits", "max"], "") == %{}
      assert Default.changed(%{"_target" => ["other"]}, "s1", %{}, schema) == :error
    end

    test "the To list's events store rows under targets" do
      outputs = [
        %{
          name: "body",
          label: "Body",
          description: "B.",
          kind: :body,
          keyed?: false,
          default?: true
        }
      ]

      assigns = %{
        prefix: "s1",
        settings: %{"target" => %{"in" => "vars", "name" => "x"}},
        outputs: outputs,
        schema: []
      }

      assert {:ok, %{"targets" => [_, _]} = settings} =
               Default.handle_field_event("add_target", %{}, assigns)

      refute Map.has_key?(settings, "target")

      assert {:ok, %{"targets" => [_]}} =
               Default.handle_field_event("remove_target", %{"row" => "0"}, %{
                 assigns
                 | settings: settings
               })
    end
  end
end
