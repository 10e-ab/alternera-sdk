defmodule BodyCase.MixProject do
  use Mix.Project

  def project do
    [
      app: :body_case,
      version: "0.1.0",
      elixir: "~> 1.19",
      # The LiveView compiler writes a step editor's colocated hooks, which
      # the proxy's `mix alternera.plugin_assets` bundles.
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      deps: deps()
    ]
  end

  def application, do: [extra_applications: [:logger]]

  # The SDK by path, since this project sits in the SDK's repository. A
  # project of your own names it by version:
  #
  #     {:alternera_plugin_sdk, "~> 0.9.0"},
  #     {:alternera_plugin_editor, "~> 0.9.0"}
  defp deps do
    [
      {:alternera_plugin_sdk, path: "../alternera_plugin_sdk"},
      {:alternera_plugin_editor, path: "../alternera_plugin_editor"},
      # `Phoenix.LiveViewTest.render_component/2` parses with it.
      {:lazy_html, ">= 0.1.0", only: :test}
    ]
  end
end
