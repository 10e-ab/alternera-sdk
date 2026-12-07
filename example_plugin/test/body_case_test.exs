defmodule BodyCaseTest do
  use ExUnit.Case, async: true
  # The contract's checks as ExUnit tests: metadata, settings that init
  # refuses or accepts, the signature, the editor, each phase.
  use Alternera.Plugin.Test.Contract

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Alternera.Plugin.Test, as: PluginTest
  alias BodyCase.Plugin

  plugin_contract(Plugin,
    settings: [
      %{"direction" => "response", "case" => "upper"},
      %{"direction" => "request", "case" => "lower"}
    ]
  )

  # Runs the step the way the pipeline runner does, with no proxy around.
  defp run(settings, phase, body) do
    step = PluginTest.step!(Plugin, settings)
    PluginTest.run_step(step, phase, body)
  end

  test "upper-cases the response body" do
    assert {:ok, "hello", %{case: :upper, bytes: 5},
            %{writes: [{%{in: :response_body}, "HELLO"}]}} =
             run(%{"direction" => "response"}, :response_body, "hello")
  end

  test "lower-cases the request body" do
    assert {:ok, "HeLLo", %{case: :lower}, %{writes: [{%{in: :request_body}, "hello"}]}} =
             run(%{"direction" => "request", "case" => "lower"}, :request_body, "HeLLo")
  end

  test "refuses a case it does not know, and says why" do
    assert Plugin.init(%{"direction" => "response", "case" => "title"}) ==
             {:error, ["case must be upper or lower"]}

    assert Plugin.init(%{"direction" => "response", "cse" => "upper"}) ==
             {:error, ["cse is not a setting"]}
  end

  test "the editor shows the chosen case" do
    html =
      render_component(BodyCase.Editor,
        id: "e",
        prefix: "p",
        settings: %{"direction" => "response", "case" => "lower"}
      )

    assert html =~ ~s(<option value="lower" selected)

    html =
      render_component(BodyCase.Editor,
        id: "e",
        prefix: "p",
        settings: %{"direction" => "response", "case" => "title"},
        setting_errors:
          Alternera.Plugin.Settings.errors(Plugin, %{"direction" => "response", "case" => "title"})
      )

    assert html =~ "Case must be upper or lower"
  end
end
