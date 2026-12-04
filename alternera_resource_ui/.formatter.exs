[
  import_deps: [:phoenix, :ash, :ash_postgres, :ecto, :ecto_sql],
  plugins: [Spark.Formatter, Phoenix.LiveView.HTMLFormatter],
  inputs: ["*.{heex,ex,exs}", "{config,lib,test}/**/*.{heex,ex,exs}"]
]
