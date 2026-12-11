defmodule Alternera.Plugin.InstallationTest do
  @moduledoc "`Alternera.Plugin.Installation`: a package's installation settings."
  use ExUnit.Case, async: true

  alias Alternera.Plugin.Installation
  alias Alternera.Plugin.Test, as: PluginTest

  @schema [
    %{
      key: "hosts",
      type: :list,
      required: false,
      default: [],
      description: "The hosts.",
      item: %{
        fields: [
          %{key: "name", type: :string, required: true, description: "Its name."},
          %{
            key: "protocol",
            type: :enum,
            required: false,
            default: :frames,
            values: [:frames, :http2],
            description: "How calls reach it."
          },
          %{
            key: "reload",
            type: :enum,
            required: false,
            default: false,
            values: [false, true, :watch],
            description: "Reloads."
          },
          %{
            key: "pool",
            type: :map,
            required: false,
            description: "Its pool.",
            fields: [
              %{key: "min", type: :integer, required: false, range: {0, 64}, description: "Min."},
              %{key: "max", type: :integer, required: false, range: {1, 64}, description: "Max."}
            ]
          },
          %{key: "env", type: :map, required: false, description: "Its environment."},
          %{key: "token", type: :string, required: false, secret: true, description: "Token."}
        ]
      }
    },
    %{key: "cache_dir", type: :string, required: false, description: "The cache."}
  ]

  defmodule WithSchema do
    use Alternera.Plugin, id: "installation-with", name: "With", description: "Has a schema."

    @impl true
    def settings_schema, do: []

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def init(settings), do: {:ok, settings}

    @impl true
    def editor, do: nil

    @impl true
    def describe(_settings), do: ""

    @impl true
    def installation_schema,
      do: [%{key: "root", type: :string, required: true, description: "The root."}]
  end

  defmodule BadSchema do
    use Alternera.Plugin, id: "installation-bad", name: "Bad", description: "A bad schema."

    @impl true
    def settings_schema, do: []

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def init(settings), do: {:ok, settings}

    @impl true
    def editor, do: nil

    @impl true
    def describe(_settings), do: ""

    @impl true
    def installation_schema do
      [
        %{key: "port", type: :integer, required: false, secret: true, description: "A port."},
        %{key: "port", type: :string, required: false, description: "Again."}
      ]
    end
  end

  defmodule Runtime do
    @behaviour Alternera.Plugin.Installation

    @impl true
    def installation_schema,
      do: [%{key: "limit", type: :integer, required: false, range: {1, 9}, description: "L."}]
  end

  describe "check/3" do
    test "takes a YAML-shaped section and gives the application environment's shape" do
      section = %{
        "hosts" => [
          %{
            "name" => "erp",
            "protocol" => "http2",
            "reload" => "watch",
            "pool" => %{"max" => 4},
            "env" => %{"PATH" => "/bin"}
          }
        ],
        "cache_dir" => "/var/cache"
      }

      assert {:ok, env} = Installation.check(@schema, section)

      assert env == [
               hosts: [
                 %{
                   name: "erp",
                   protocol: :http2,
                   reload: :watch,
                   pool: %{max: 4},
                   env: %{"PATH" => "/bin"}
                 }
               ],
               cache_dir: "/var/cache"
             ]
    end

    test "takes Elixir config's shape: atom keys, keyword lists, atom values" do
      section = [hosts: [[name: "erp", protocol: :http2, reload: true, env: [HOME: "/h"]]]]

      assert {:ok, [hosts: [host]]} = Installation.check(@schema, section)
      assert host == %{name: "erp", protocol: :http2, reload: true, env: %{"HOME" => "/h"}}
    end

    test "fills defaults and takes nothing as an empty section" do
      assert {:ok, [hosts: []]} = Installation.check(@schema, nil)
      assert {:ok, [hosts: []]} = Installation.check(@schema, [])

      assert {:ok, [hosts: [%{protocol: :frames, reload: false}]]} =
               Installation.check(@schema, %{"hosts" => [%{"name" => "a"}]})

      assert {:ok, [hosts: [%{reload: true}]]} =
               Installation.check(@schema, %{"hosts" => [%{"name" => "a", "reload" => "true"}]})
    end

    test "gives every error with its path, the field's name not repeated" do
      section = %{
        "hosts" => [
          %{"name" => "erp", "pool" => %{"max" => 100}},
          %{"protocol" => "carrier-pigeon", "colour" => "blue"}
        ],
        "extra" => 1
      }

      assert {:error, errors} = Installation.check(@schema, section)

      texts = Enum.map(errors, &Installation.error_text("alternera_plugin_x", &1))

      assert "alternera_plugin_x.extra is not a setting" in texts
      assert "alternera_plugin_x.hosts[0].pool.max must be a whole number from 1 to 64" in texts
      assert "alternera_plugin_x.hosts[1].colour is not a setting" in texts
      assert "alternera_plugin_x.hosts[1].name is required" in texts
      assert "alternera_plugin_x.hosts[1].protocol must be frames or http2" in texts
      assert length(errors) == 5
    end

    test "an empty string is a value, not an absent one" do
      schema = [%{key: "root", type: :string, required: true, min_length: 1, description: "R."}]

      assert {:error, [%{path: ["root"], message: "must be text of at least 1 bytes"}]} =
               Installation.check(schema, %{"root" => ""})
    end

    test "a section that is not an object" do
      assert {:error, [%{path: [], message: "must be an object"}]} =
               Installation.check(@schema, "hosts")

      assert {:error, [%{path: []}]} = Installation.check(@schema, [1, 2])
    end
  end

  test "path_text/1 names a path as the file does" do
    assert Installation.path_text(["hosts", 0, "pool", "max"]) == "hosts[0].pool.max"
    assert Installation.path_text([]) == ""
  end

  describe "secrets" do
    test "secret_paths/2 finds the secret values at any depth" do
      section = %{"hosts" => [%{"name" => "a"}, %{"name" => "b", "token" => "t"}]}
      assert Installation.secret_paths(@schema, section) == [["hosts", 1, "token"]]
    end

    test "mask/2 hides them in either shape" do
      assert Installation.mask(@schema, %{"hosts" => [%{"name" => "b", "token" => "t"}]}) ==
               %{"hosts" => [%{"name" => "b", "token" => "********"}]}

      assert Installation.mask(@schema, hosts: [%{name: "b", token: "t"}]) ==
               [hosts: [%{name: "b", token: "********"}]]
    end

    test "schema_problems/1 refuses a secret that is not text" do
      assert Installation.schema_problems(BadSchema.installation_schema()) ==
               ["port: secret: true is for a :string field or a :map without fields"]
    end
  end

  describe "finding a package's schema" do
    test "schema/1 reads the callback, nil without one" do
      assert [%{key: "root"}] = Installation.schema(WithSchema)
      assert Installation.schema(Runtime) |> hd() |> Map.fetch!(:key) == "limit"
      assert Installation.schema(String) == nil
    end

    test "schema_for_app/2: the module the application names, else its one plugin's" do
      app = :alternera_installation_test_app
      assert Installation.schema_for_app(app, [String]) == nil
      assert [%{key: "root"}] = Installation.schema_for_app(app, [String, WithSchema])

      assert_raise ArgumentError, ~r/more than one plugin/, fn ->
        Installation.schema_for_app(app, [WithSchema, BadSchema])
      end

      Application.put_env(app, :installation_schema, Runtime)
      on_exit(fn -> Application.delete_env(app, :installation_schema) end)
      assert [%{key: "limit"}] = Installation.schema_for_app(app, [WithSchema])
    end
  end

  test "the contract kit checks an installation schema" do
    assert PluginTest.installation_problems(WithSchema) == []

    assert PluginTest.installation_problems(BadSchema) == [
             "port: an integer has a {min, max} range",
             "installation_schema/0 repeats a key",
             "port: secret: true is for a :string field or a :map without fields"
           ]
  end

  @variants [
    %{
      key: "routes",
      type: :list,
      required: false,
      description: "The routes.",
      item: %{
        tag: "kind",
        variants: [
          %{
            value: "http",
            description: "Over HTTP.",
            fields: [
              %{key: "token", type: :string, required: false, secret: true, description: "T."}
            ]
          },
          %{
            value: "queue",
            description: "From a queue.",
            fields: [
              %{key: "password", type: :string, required: false, secret: true, description: "P."}
            ]
          }
        ]
      }
    },
    %{key: "env", type: :map, required: false, secret: true, description: "Secret variables."}
  ]

  describe "review fixes" do
    test "mask/2 hides every variant's secrets in a row whose tag names none" do
      section = %{"routes" => [%{"kind" => "htp", "token" => "s3cr3t", "password" => "p"}]}

      assert Installation.mask(@variants, section) ==
               %{
                 "routes" => [%{"kind" => "htp", "token" => "********", "password" => "********"}]
               }
    end

    test "an atom tag names the variant of its text, and comes back as text" do
      assert {:ok, [routes: [row]]} =
               Installation.check(@variants, routes: [%{kind: :http, token: "t"}])

      assert row == %{kind: "http", token: "t"}

      assert Installation.mask(@variants, routes: [%{kind: :http, token: "t"}]) ==
               [routes: [%{kind: :http, token: "********"}]]
    end

    test "a secret map masks its values and keeps its keys" do
      assert Installation.mask(@variants, %{"env" => %{"DB_PASSWORD" => "hunter2"}}) ==
               %{"env" => %{"DB_PASSWORD" => "********"}}

      assert Installation.schema_problems(@variants) == []
    end

    test "a key named twice, as an atom and as text, is an error" do
      assert {:error, [%{path: ["routes", 0, "token"], message: "is named twice"}]} =
               Installation.check(@variants, %{
                 "routes" => [%{"kind" => "http", :token => "a", "token" => "b"}]
               })
    end

    test "an item's error reads without \"the item\"" do
      schema = [%{key: "names", type: :list, item: :string, required: false, description: "N."}]
      assert {:error, [error]} = Installation.check(schema, %{"names" => [1]})
      assert Installation.error_text("", error) == "names[0] must be text"
    end

    test "schema_for_app/2 takes false as no module" do
      app = :alternera_installation_false_app
      Application.put_env(app, :installation_schema, false)
      on_exit(fn -> Application.delete_env(app, :installation_schema) end)
      assert [%{key: "root"}] = Installation.schema_for_app(app, [WithSchema])
    end

    test "a step's enum keeps text values; an installation schema's may list atoms" do
      field = %{key: "mode", type: :enum, values: [:a, :b], required: false, description: "M."}

      assert PluginTest.schema_field_problems(field) == ["mode: a step's enum lists text values"]
      assert PluginTest.schema_field_problems(%{field | values: ["a", "b"]}) == []
      assert PluginTest.installation_problems(WithSchema) == []
    end
  end
end
