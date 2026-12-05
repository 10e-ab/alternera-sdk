defmodule AlterneraPluginSdk.MixProject do
  use Mix.Project

  @version "0.9.1"
  @source_url "https://github.com/10e-ab/alternera-sdk"

  def project do
    [
      app: :alternera_plugin_sdk,
      version: @version,
      description:
        "The contract an Alternera pipeline plugin implements: the Alternera.Plugin behaviour, the step modules under it, and a test kit that needs no proxy.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      mod: {Alternera.Plugin.Application, []},
      extra_applications: [:logger, :inets],
      env: [host: Alternera.Plugin.Test.Host]
    ]
  end

  defp deps do
    [
      {:jason, "~> 1.2"},
      # JSON Schema 2020-12 and draft 7 (`Plugin.Provisional.JsonSchema`).
      {:jsv, "~> 0.28.3"},
      # JSON Schema drafts 4 and 6, as read before `jsv`.
      {:json_xema, "~> 0.6"},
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
      source_url_pattern: "#{@source_url}/blob/v#{@version}/alternera_plugin_sdk/%{path}#L%{line}"
    ]
  end
end
