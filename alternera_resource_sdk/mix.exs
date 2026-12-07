defmodule AlterneraResourceSdk.MixProject do
  use Mix.Project

  @version "0.10.0"
  @source_url "https://github.com/10e-ab/alternera-sdk"

  def project do
    [
      app: :alternera_resource_sdk,
      version: @version,
      description:
        "The contract of an Alternera resource package: Ash resources of reference data the proxy hosts, with a test kit.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      env: [host: Alternera.Resource.Test.Host]
    ]
  end

  # The sample domain the SDK's own tests run the contract kit on.
  defp elixirc_paths(:test), do: ["lib", "test/fixtures"]
  defp elixirc_paths(_), do: ["lib"]

  # Inside a proxy build these resolve to the proxy's locked copies.
  defp deps do
    [
      {:ash, "~> 3.37"},
      {:ash_postgres, "~> 2.15"},
      {:ash_json_api, "~> 1.8"},
      {:ash_paper_trail, "~> 0.8"},
      {:spark, "~> 2.7"},
      # The SAT solver Ash policies need, as in the proxy.
      {:picosat_elixir, "~> 0.2"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:jason, "~> 1.2"},
      # Spark.Formatter (see .formatter.exs) needs it.
      {:sourceror, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => @source_url, "Alternera" => "https://github.com/10e-ab/alternera"},
      files: ~w(lib priv mix.exs README.md LICENSE NOTICE)
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md"],
      source_ref: "v#{@version}",
      source_url_pattern:
        "#{@source_url}/blob/v#{@version}/alternera_resource_sdk/%{path}#L%{line}"
    ]
  end
end
