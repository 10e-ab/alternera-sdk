defmodule AlterneraUiKit.MixProject do
  use Mix.Project

  @version "0.10.1"
  @source_url "https://github.com/10e-ab/alternera-sdk"

  def project do
    [
      app: :alternera_ui_kit,
      version: @version,
      description:
        "Alternera's look as Phoenix function components, for step editors and resource package UIs.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      elixir: "~> 1.19",
      # The LiveView compiler writes the chart's colocated hook for the
      # proxy's `mix alternera.plugin_assets` to bundle.
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:phoenix_live_view, "~> 1.2.0"},
      {:jason, "~> 1.2"},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => @source_url, "Alternera" => "https://github.com/10e-ab/alternera"},
      files: ~w(lib mix.exs README.md LICENSE NOTICE)
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md"],
      source_ref: "v#{@version}",
      source_url_pattern: "#{@source_url}/blob/v#{@version}/alternera_ui_kit/%{path}#L%{line}"
    ]
  end
end
