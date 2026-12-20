defmodule AlterneraResourceUi.MixProject do
  use Mix.Project

  @version "0.10.0"
  @source_url "https://github.com/10e-ab/alternera-sdk"

  def project do
    [
      app: :alternera_resource_ui,
      version: @version,
      description:
        "The contract of an Alternera resource package's own UI, drawn inside the proxy.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      # The LiveView compiler writes colocated hooks for the proxy's
      # `mix alternera.plugin_assets` to bundle.
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger], env: [host: Alternera.Resource.UI.Test.Host]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Inside a proxy build these resolve to the proxy's locked copies.
  defp deps do
    [
      sibling(:alternera_resource_sdk),
      sibling(:alternera_ui_kit),
      {:phoenix_live_view, "~> 1.2.0"},
      {:jason, "~> 1.4"},
      {:lazy_html, ">= 0.1.0", only: :test},
      # Spark.Formatter (see .formatter.exs) needs it.
      {:sourceror, "~> 1.7", only: [:dev, :test], runtime: false},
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
      source_url_pattern:
        "#{@source_url}/blob/v#{@version}/alternera_resource_ui/%{path}#L%{line}"
    ]
  end

  # A sibling package of this repository: by path here, so the packages
  # change together, and by version in the published package, which a Hex
  # package must be (`ALTERNERA_SDK_PUBLISH=1 mix hex.publish`).
  defp sibling(app) do
    case System.get_env("ALTERNERA_SDK_PUBLISH") do
      unset when unset in [nil, ""] -> {app, path: "../#{app}"}
      _publish -> {app, "~> " <> sibling_version(app)}
    end
  end

  # The sibling's own release, from its `mix.exs`: the packages are released
  # apart, so this one's version need not be one the sibling has.
  defp sibling_version(app) do
    source = File.read!(Path.join([__DIR__, "..", "#{app}", "mix.exs"]))
    [_whole, version] = Regex.run(~r/@version "([^"]+)"/, source)
    version
  end
end
