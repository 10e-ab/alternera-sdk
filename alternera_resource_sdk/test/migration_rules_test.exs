defmodule Alternera.Resource.MigrationRulesTest do
  @moduledoc """
  The contract kit refuses a package migration that creates a function
  outside the package's own schema (it would replace the host's, Ash's
  among them), and one whose module is not named for the package (every
  package's migrations share `Alternera.Resource.Repo.Migrations`).
  """
  use ExUnit.Case, async: true

  alias Alternera.Resource.Test.Contract

  @moduletag :tmp_dir

  defp migration(dir, file, module, body) do
    path = Path.join([dir, "migrations", file])
    File.mkdir_p!(Path.dirname(path))

    File.write!(path, """
    defmodule Alternera.Resource.Repo.Migrations.#{module} do
      use Ecto.Migration
      def up do
        #{body}
      end
      def down, do: :ok
    end
    """)
  end

  test "the sample package's migrations pass" do
    assert :ok =
             Contract.assert_package_migrations(
               Alternera.Resource.Sample,
               "test/fixtures/priv/resource_repo"
             )
  end

  test "a function created outside the package's schema is refused", %{tmp_dir: dir} do
    migration(dir, "1_sample_fns.exs", "SampleFns", ~S'''
    execute("CREATE OR REPLACE FUNCTION ash_elixir_or(a boolean) RETURNS boolean AS $$ SELECT a $$ LANGUAGE SQL")
    ''')

    error =
      assert_raise ExUnit.AssertionError, fn ->
        Contract.assert_package_migrations(Alternera.Resource.Sample, dir)
      end

    assert error.message =~ "creates a function outside"
  end

  test "a function in the package's own schema is allowed", %{tmp_dir: dir} do
    migration(dir, "1_sample_fns.exs", "SampleFns", ~S'''
    execute(~s|CREATE FUNCTION "resources_sample".helper() RETURNS int AS $$ SELECT 1 $$ LANGUAGE SQL|)
    ''')

    assert :ok = Contract.assert_package_migrations(Alternera.Resource.Sample, dir)
  end

  test "a migration module not named for the package is refused", %{tmp_dir: dir} do
    migration(
      dir,
      "1_initial.exs",
      "Initial",
      ~S'create table(:things, prefix: "resources_sample")'
    )

    error =
      assert_raise ExUnit.AssertionError, fn ->
        Contract.assert_package_migrations(Alternera.Resource.Sample, dir)
      end

    assert error.message =~ "Alternera.Resource.Repo.Migrations.Sample"
  end
end
