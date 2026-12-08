defmodule Alternera.Plugin.SettingsCastTest do
  @moduledoc "`Alternera.Plugin.Settings` and `use Alternera.Plugin, settings: :cast`."
  use ExUnit.Case, async: true

  alias Alternera.Plugin.SettingError
  alias Alternera.Plugin.Settings

  defmodule Throttle do
    use Alternera.Plugin,
      id: "cast-throttle",
      name: "Throttle",
      description: "Throttles.",
      settings: :cast

    @impl true
    def settings_schema do
      [
        %{
          key: "name",
          type: :string,
          required: true,
          configurable: false,
          trim: true,
          max_length: 20,
          pattern: "^[a-z_]+$",
          description: "The gate."
        },
        %{key: "calls", type: :integer, required: false, range: {1, 100}, description: "Calls."},
        %{
          key: "per_ms",
          type: :integer,
          required: false,
          range: {1, 60_000},
          description: "Per."
        },
        %{
          key: "max_concurrent",
          type: :integer,
          required: false,
          range: {1, 50},
          description: "At once."
        },
        %{
          key: "max_wait_ms",
          type: :integer,
          required: false,
          range: {0, 300_000},
          default: 10_000,
          description: "Wait."
        },
        %{
          key: "mode",
          type: :enum,
          required: false,
          values: ["queue", "reject"],
          aliases: %{"wait" => "queue"},
          description: "Mode."
        }
      ]
    end

    @impl true
    def settings_rules,
      do: [
        {:together, ["calls", "per_ms"]},
        {:at_least_one, [["calls", "per_ms"], "max_concurrent"]}
      ]

    @impl true
    def settings_opts(%Settings{values: values}) do
      if values["name"] == "forbidden",
        do: {:error, [SettingError.new(["name"], "name is taken")]},
        else:
          {:ok,
           Map.take(values, ["name", "calls", "per_ms", "max_concurrent", "max_wait_ms", "mode"])}
    end

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def describe(_settings), do: "throttle"
  end

  defmodule Rows do
    use Alternera.Plugin,
      id: "cast-rows",
      name: "Rows",
      description: "Sets values.",
      directional: true,
      settings: :cast

    alias Alternera.Plugin.Location

    @impl true
    def settings_schema do
      [
        %{
          key: "values",
          type: :list,
          required: true,
          configurable: false,
          item_label: "Set value",
          min_items: 1,
          description: "The values.",
          item: %{
            fields: [
              Location.schema_field("to", "Where.", role: :target),
              %{key: "value", type: :json, required: false, description: "The value."},
              %{key: "default", type: :json, required: false, description: "Else."}
            ],
            rules: [{:at_most_one, ["value", "default"]}]
          }
        },
        %{key: "only_after", type: :boolean, required: false, description: "After."}
      ]
    end

    @impl true
    def settings_rules, do: [{:only_when, "only_after", direction: [:response]}]

    @impl true
    def settings_opts(%Settings{} = cast),
      do: {:ok, %{values: cast.values, direction: cast.direction}}

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def editor, do: nil

    @impl true
    def describe(_settings), do: "rows"
  end

  defmodule Refusing do
    use Alternera.Plugin,
      id: "cast-refusing",
      name: "Refusing",
      description: "Refuses.",
      refuses: %{"throttled" => 429},
      settings: :cast

    @impl true
    def settings_schema,
      do: [
        %{
          key: "limit",
          type: :integer,
          required: true,
          configurable: false,
          range: {1, 9},
          description: "L."
        }
      ]

    @impl true
    def settings_opts(%Settings{values: values}), do: {:ok, values}

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def describe(_settings), do: "refusing"
  end

  defmodule Routed do
    use Alternera.Plugin,
      id: "cast-routed",
      name: "Routed",
      description: "Routes.",
      directional: true,
      settings: :cast

    @outputs [
      %{
        name: "body",
        label: "Body",
        description: "B.",
        kind: :body,
        keyed?: false,
        default?: true
      }
    ]

    @impl true
    def outputs, do: @outputs

    @impl true
    def settings_schema, do: [Alternera.Plugin.Targets.schema_field(@outputs)]

    @impl true
    def settings_opts(%Settings{targets: targets}), do: {:ok, %{targets: length(targets)}}

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def editor, do: nil

    @impl true
    def describe(_settings), do: "routed"
  end

  defmodule Publish do
    use Alternera.Plugin,
      id: "cast-publish",
      name: "Publish",
      description: "Publishes.",
      directional: true,
      settings: :cast

    alias Alternera.Plugin.Location

    @impl true
    def settings_schema do
      [
        %{
          key: "operation",
          type: :enum,
          values: ["publish"],
          required: true,
          configurable: false,
          description: "O."
        },
        %{
          key: "destination",
          type: :string,
          required: true,
          configurable: false,
          description: "D."
        },
        %{key: "proxy_user_id", type: :string, required: false, description: "U."},
        %{
          key: "properties",
          type: :list,
          required: false,
          item_label: "property",
          description: "P.",
          item: %{
            fields: [
              %{key: "name", type: :string, required: true, max_length: 256, description: "N."},
              %{key: "value", type: :string, required: true, role: :template, description: "V."}
            ]
          }
        },
        %{
          key: "groups",
          type: :list,
          required: false,
          description: "G.",
          item: %{
            fields: [
              %{key: "label", type: :string, required: true, max_length: 5, description: "L."},
              %{
                key: "items",
                type: :list,
                required: false,
                description: "I.",
                item: %{
                  fields: [
                    %{key: "n", type: :integer, required: true, range: {1, 9}, description: "N."},
                    Location.schema_field("to", "T.", required: false, role: :target)
                  ]
                }
              }
            ]
          }
        }
      ]
    end

    @impl true
    def settings_opts(%Settings{} = cast) do
      properties =
        for {row, index} <- Settings.rows(cast, ["properties"]),
            do: {row["name"], row["value"], index}

      items =
        for {_group, g} <- Settings.rows(cast, ["groups"]),
            {item, i} <- Settings.rows(cast, ["groups", g, "items"]),
            do: {g, i, item["n"]}

      refused =
        for {"refused", _value, index} <- properties,
            do: SettingError.new(["properties", index, "name"], "name is refused")

      cond do
        cast.values["destination"] == "closed" ->
          {:error, [SettingError.new(["destination"], "destination is closed")]}

        cast.values["destination"] == "never" ->
          {:error, ["not today"]}

        cast.values["destination"] == "silent" ->
          {:error, []}

        refused != [] ->
          {:error, refused}

        true ->
          {:ok, %{properties: properties, items: items, locations: Map.keys(cast.locations)}}
      end
    end

    @impl true
    def call(_inputs, _opts, _context), do: {:ok, []}

    @impl true
    def editor, do: nil

    @impl true
    def describe(_settings), do: "publish"
  end

  defp keys(errors), do: Enum.map(errors, &{&1.key, &1.rule})

  describe "cast/3" do
    test "fills defaults, trims, reads aliases and keeps the raw settings" do
      settings = %{"name" => "  gate_a ", "max_concurrent" => 2, "mode" => "wait"}
      assert {:ok, %Settings{values: values, raw: ^settings}} = Settings.cast(Throttle, settings)

      assert values == %{
               "name" => "gate_a",
               "max_concurrent" => 2,
               "max_wait_ms" => 10_000,
               "mode" => "queue"
             }
    end

    test "collects every error, each at its key with its rule" do
      settings = %{"name" => "Bad Name!", "calls" => 0, "mode" => "x", "nope" => 1}
      assert {:error, errors} = Settings.cast(Throttle, settings)

      assert keys(errors) --
               [
                 {["nope"], :unknown},
                 {["name"], :pattern},
                 {["calls"], :range},
                 {["mode"], :enum},
                 {["per_ms"], :together},
                 {["calls"], :at_least_one}
               ] == []

      assert Enum.find(errors, &(&1.key == ["calls"])).message ==
               "calls must be a whole number from 1 to 100"
    end

    test "nil is no settings; a list is not an object; atom keys are refused" do
      assert {:error, [%SettingError{key: ["name"], rule: :required} | _]} =
               Settings.cast(Throttle, nil)

      assert {:error, [%SettingError{key: [], rule: :object}]} = Settings.cast(Throttle, [1])
      assert {:error, errors} = Settings.cast(Throttle, %{name: "a"})
      assert {[], :type} in keys(errors)
    end

    test "the rules over the top level" do
      assert {:error, errors} = Settings.cast(Throttle, %{"name" => "a"})
      assert {["calls"], :at_least_one} in keys(errors)
      assert {:ok, _} = Settings.cast(Throttle, %{"name" => "a", "calls" => 1, "per_ms" => 10})
    end

    test "a directional plugin's direction, rows, row rules and only_when" do
      to = %{"in" => "request_headers", "name" => "x-a"}
      ok = %{"direction" => "request", "values" => [%{"to" => to, "value" => 1}]}

      assert {:ok, %Settings{direction: :request, side: :request, locations: locations}} =
               Settings.cast(Rows, ok)

      assert %{in: :request_headers} = locations[["values", 0, "to"]]

      assert {:error, [%SettingError{key: ["direction"], rule: :direction}]} =
               Settings.cast(Rows, %{ok | "direction" => "sideways"})

      both = %{
        ok
        | "values" => [%{"to" => to, "value" => 1}, %{"to" => to, "value" => 1, "default" => 2}]
      }

      assert {:error, [%SettingError{key: ["values", 1, "default"], rule: :at_most_one} = error]} =
               Settings.cast(Rows, both)

      assert Settings.message(Rows, error) ==
               "Set value 2: value and default cannot be set together"

      assert {:error, [%SettingError{key: ["only_after"], rule: :only_when}]} =
               Settings.cast(Rows, Map.put(ok, "only_after", true))

      assert {:error, [%SettingError{key: ["values"], rule: :items}]} =
               Settings.cast(Rows, %{ok | "values" => []})
    end

    test "a location the direction cannot write is refused at it, with its role" do
      settings = %{
        "direction" => "request",
        "values" => [%{"to" => %{"in" => "response_headers", "name" => "x"}}]
      }

      assert {:error, [%SettingError{key: ["values", 0, "to"], role: :target, rule: :location}]} =
               Settings.cast(Rows, settings)
    end

    test "a refusing plugin's on_refusal is the adapter's" do
      assert {:ok, %Settings{values: %{"limit" => 3}}} =
               Settings.cast(Refusing, %{"limit" => 3, "on_refusal" => "skip_to_after"})
    end
  end

  describe "numbers stored as text" do
    @numbers [
      %{key: "n", type: :integer, required: false, range: {1, 600}, description: "N."},
      %{key: "x", type: :number, required: false, description: "X."}
    ]

    test "an :integer reads a trimmed, optionally signed string of digits as its number" do
      for {text, number} <- [{"5", 5}, {" 404 ", 404}, {"+7", 7}, {"0012", 12}] do
        settings = %{"n" => text}
        assert {:ok, cast} = Settings.cast_schema(@numbers, settings)
        assert cast.values["n"] === number
        assert cast.raw == settings
      end
    end

    test "an :integer refuses any other text, and the range applies to the number" do
      for text <- ["5s", "5.0", "1e3", "  ", "-", "5 5", "0x10"] do
        assert {:error, [%SettingError{key: ["n"], rule: :type}]} =
                 Settings.cast_schema(@numbers, %{"n" => text}),
               "accepted #{inspect(text)}"
      end

      assert {:error, [%SettingError{key: ["n"], rule: :range}]} =
               Settings.cast_schema(@numbers, %{"n" => "-2"})

      assert {:error, [%SettingError{key: ["n"], rule: :range}]} =
               Settings.cast_schema(@numbers, %{"n" => "601"})

      # "" is absent where a Configuration step may fill the field; elsewhere
      # it is text that is no number.
      assert {:error, [%SettingError{key: ["n"], rule: :type}]} =
               Settings.cast_schema(@numbers, %{"n" => ""}, configurable: [])
    end

    test "a stored digit string loads as its number" do
      assert {:ok, %{"calls" => 5}} =
               Throttle.init(%{"name" => "a", "calls" => " 5", "per_ms" => "1"})
    end

    test "a :number also reads a decimal with digits on both sides of its point" do
      for {text, number} <- [{"2", 2}, {" -2.5", -2.5}, {"0.25", 0.25}] do
        assert {:ok, cast} = Settings.cast_schema(@numbers, %{"x" => text})
        assert cast.values["x"] === number
      end

      for text <- [".5", "5.", "1e3", "2,5", "  ", "abc"] do
        assert {:error, [%SettingError{key: ["x"], rule: :type}]} =
                 Settings.cast_schema(@numbers, %{"x" => text}),
               "accepted #{inspect(text)}"
      end
    end
  end

  describe "a map's key_pattern and a variant's only" do
    @schema [
      %{key: "headers", type: :map, required: false, key_pattern: "^[a-z-]+$", description: "H."},
      %{
        key: "rules",
        type: :list,
        required: false,
        description: "R.",
        item: %{
          tag: "type",
          variants: [
            %{value: "query", description: "Q.", fields: [], only: %{"direction" => ["request"]}},
            %{value: "body", description: "B.", fields: []}
          ]
        }
      }
    ]

    test "each key the pattern refuses is an error at its key" do
      assert {:error, [%SettingError{key: ["headers", "X_Bad"], rule: :pattern} = error]} =
               Settings.cast_schema(@schema, %{"headers" => %{"x-ok" => "1", "X_Bad" => "2"}})

      assert error.message == ~s(headers key "X_Bad" must match ^[a-z-]+$)
    end

    test "a variant's only refuses it on settings whose key holds another value" do
      rules = [%{"type" => "body"}, %{"type" => "query"}]

      assert {:ok, _} =
               Settings.cast_schema(@schema, %{"direction" => "request", "rules" => rules},
                 directional: true
               )

      assert {:error, [%SettingError{key: ["rules", 1, "type"], rule: :variant} = error]} =
               Settings.cast_schema(@schema, %{"direction" => "response", "rules" => rules},
                 directional: true
               )

      assert error.message == "type query is only for a direction of request"
    end

    test "a variant's only reads a top-level key's default when the settings leave it out" do
      schema = [
        %{key: "mode", type: :string, required: false, default: "strict", description: "M."},
        %{
          key: "rows",
          type: :list,
          required: false,
          description: "R.",
          item: %{
            tag: "type",
            variants: [
              %{value: "a", description: "A.", fields: [], only: %{"mode" => ["strict"]}}
            ]
          }
        }
      ]

      assert {:ok, _} = Settings.cast_schema(schema, %{"rows" => [%{"type" => "a"}]})

      assert {:error, [%SettingError{key: ["rows", 0, "type"], rule: :variant}]} =
               Settings.cast_schema(schema, %{"mode" => "loose", "rows" => [%{"type" => "a"}]})

      assert [] = Settings.schema_problems(schema)
    end

    test "an only of the wrong shape is a schema problem, not a crash" do
      variant = fn only -> %{value: "a", description: "A.", fields: [], only: only} end

      schema = fn only ->
        [
          %{
            key: "rows",
            type: :list,
            required: false,
            description: "R.",
            item: %{tag: "type", variants: [variant.(only)]}
          }
        ]
      end

      assert ["rows's \"a\" only: direction is a list of the string values it allows"] =
               Settings.schema_problems(schema.(%{"direction" => [:request]}), [],
                 directional: true
               )

      assert ["rows's \"a\" only names \"mode\", not a top-level key"] =
               Settings.schema_problems(schema.(%{"mode" => ["x"]}))

      assert ["rows's \"a\" only is a map of top-level keys to the values they allow"] =
               Settings.schema_problems(schema.(["request"]))

      settings = %{"direction" => "request", "rows" => [%{"type" => "a"}]}

      assert {:ok, _} =
               Settings.cast_schema(schema.(%{"direction" => [:request]}), settings,
                 directional: true
               )

      assert {:error, [%SettingError{rule: :variant}]} =
               Settings.cast_schema(schema.(%{"direction" => "response"}), settings,
                 directional: true
               )
    end

    test "a key_pattern that does not compile is a schema problem" do
      field = %{key: "h", type: :map, required: false, key_pattern: "(", description: "H."}

      assert ["h: key_pattern is a regular expression's source text"] =
               Settings.schema_problems([field])
    end
  end

  describe "the generated init/1 and load/1" do
    test "init/1 renders the errors; settings_opts/1's own errors pass through" do
      assert {:ok, %{"name" => "a", "calls" => 1}} =
               Throttle.init(%{"name" => "a", "calls" => 1, "per_ms" => 1})

      assert {:error, ["name is taken"]} =
               Throttle.init(%{"name" => "forbidden", "max_concurrent" => 1})

      assert {:error, [message]} = Throttle.init(%{"name" => "a", "max_concurrent" => 99})
      assert message == "max_concurrent must be a whole number from 1 to 50"
    end

    test "errors/2 answers keyed errors, settings_opts/1's included" do
      assert [%SettingError{key: ["name"], rule: :plugin}] =
               Settings.errors(Throttle, %{"name" => "forbidden", "max_concurrent" => 1})
    end

    test "load/1 skips a bad row and an optional value, and refuses a missing required one" do
      to = %{"in" => "request_headers", "name" => "x-a"}

      settings = %{
        "direction" => "request",
        "values" => [%{"to" => to, "value" => 1}, %{"to" => %{"in" => "nowhere"}}],
        "stale" => true
      }

      assert {:ok, %{values: %{"values" => [_one]}}, skipped} = Rows.load(settings)
      assert length(skipped) == 2
      assert Enum.any?(skipped, &(&1 =~ "Set value 2:"))

      # A row missing a required field, and one breaking a row rule, go too.
      rows = [%{"to" => to}, %{"value" => 1}, %{"to" => to, "value" => 1, "default" => 2}]

      assert {:ok, %{values: %{"values" => [%{"to" => ^to}]}}, [_, _]} =
               Rows.load(%{"direction" => "request", "values" => rows})

      assert {:error, _} = Rows.load(%{"direction" => "request"})
      assert {:error, _} = Rows.load(%{"direction" => "sideways", "values" => [%{"to" => to}]})

      assert {:ok, %{"name" => "a"}, [_skipped]} =
               Throttle.load(%{"name" => "a", "max_concurrent" => 1, "mode" => "nope"})
    end

    test "a lenient load keeps every kept row at its stored index" do
      settings = %{
        "operation" => "publish",
        "direction" => "request",
        "destination" => "orders",
        "proxy_user_id" => "0192f0c4-0000-7000-8000-000000000001",
        "properties" => [
          %{"name" => String.duplicate("n", 300), "value" => "${method}"},
          %{"name" => "origin", "value" => "${path}"}
        ]
      }

      assert {:ok, %{properties: [{"origin", "${path}", 1}]},
              ["skipped: property 1: name must be text of at most 256 bytes"]} =
               Publish.load(settings)

      # The cast itself: raw as stored, the skipped path, the kept indexes.
      skip = [["properties", 0]]
      assert {:ok, cast} = Settings.cast(Publish, settings, skip: skip)
      assert cast.raw == settings
      assert cast.skipped == skip
      assert cast.kept_rows == %{["properties"] => [1]}

      # An error settings_opts/1 keys at the stored index renders that row.
      refused = put_in(settings, ["properties", Access.at(1), "name"], "refused")

      assert {:ok, %{properties: []},
              [
                "skipped: property 1: name must be text of at most 256 bytes",
                "skipped: property 2: name is refused"
              ]} = Publish.load(refused)

      # init/1 stays strict: the hook's row error refuses the step.
      strict = put_in(refused, ["properties", Access.at(0), "name"], "ok")
      assert {:error, ["property 2: name is refused"]} = Publish.init(strict)
    end

    test "a hook error keyed in a row skips the row; any other fails the load" do
      base = %{"operation" => "publish", "direction" => "request", "destination" => "orders"}

      rows = [
        %{"name" => "refused", "value" => "${a}"},
        %{"name" => "kept", "value" => "${b}"},
        %{"name" => "refused", "value" => "${c}"}
      ]

      assert {:ok, %{properties: [{"kept", "${b}", 1}]}, [_, _]} =
               Publish.load(Map.put(base, "properties", rows))

      assert {:error, ["destination is closed"]} =
               Publish.load(%{base | "destination" => "closed"})

      assert {:error, ["not today"]} = Publish.load(%{base | "destination" => "never"})

      assert {:error, ["settings_opts/1 refused the settings"]} =
               Publish.load(%{base | "destination" => "silent"})
    end

    test "nested lists: an inner row goes alone, every index stays stored" do
      to = %{"in" => "request_headers", "name" => "x-a"}

      settings = %{
        "operation" => "publish",
        "direction" => "request",
        "destination" => "orders",
        "groups" => [
          %{"label" => "much too long"},
          %{"label" => "b", "items" => [%{"n" => 0}, %{"n" => 2, "to" => to}, %{"n" => 3}]}
        ]
      }

      assert {:ok, opts, [_, _]} = Publish.load(settings)
      assert opts.items == [{1, 1, 2}, {1, 2, 3}]
      assert opts.locations == [["groups", 1, "items", 1, "to"]]

      assert {:ok, cast} =
               Settings.cast(Publish, settings, skip: [["groups", 0], ["groups", 1, "items", 0]])

      assert Settings.rows(cast, ["groups", 1, "items"]) |> Enum.map(&elem(&1, 1)) == [1, 2]
      assert Settings.rows(cast, ["groups", 0, "items"]) == []
      assert Settings.rows(cast, ["nowhere"]) == []
    end

    test "a To list stored as one target that no longer parses is skipped" do
      bad = %{"direction" => "request", "target" => %{"in" => "response_headers", "name" => "x"}}
      assert {:ok, %{targets: 0}, [skipped]} = Routed.load(bad)
      assert skipped =~ "To row 1:"
    end

    test "a refusing plugin's load/1 checks on_refusal and loads the rest" do
      assert {:ok, %{"limit" => 3}, []} = Refusing.load(%{"limit" => 3, "on_refusal" => "fail"})
      assert {:error, [_ | _]} = Refusing.load(%{"limit" => 3, "on_refusal" => "nope"})
      assert {:error, [_ | _]} = Refusing.load(%{})
    end

    test "__call__ says settings: :cast; the default editor is named" do
      assert Settings.cast?(Throttle)
      assert Throttle.editor() == Alternera.Plugin.Editor.Default
      assert Rows.editor() == nil
    end
  end

  describe "the contract kit's check" do
    test "a cast plugin round-trips" do
      assert Alternera.Plugin.Test.cast_problems(Throttle, [
               %{},
               %{"name" => "a", "max_concurrent" => 1}
             ]) == []

      to = %{"in" => "request_headers", "name" => "x-a"}

      assert Alternera.Plugin.Test.cast_problems(Rows, [
               %{"direction" => "request", "values" => [%{"to" => to}]}
             ]) == []
    end

    test "none casting is a problem" do
      assert [message] = Alternera.Plugin.Test.cast_problems(Throttle, [%{}])
      assert message =~ "casts none"
    end
  end

  describe "schema_problems/2 and drawable?/1" do
    test "a rule naming no field, a broken pattern and a bad default" do
      schema = [
        %{key: "a", type: :string, required: false, pattern: "(", description: "A."},
        %{key: "b", type: :integer, required: false, range: {1, 2}, default: 5, description: "B."}
      ]

      problems = Settings.schema_problems(schema, [{:together, ["a", "c"]}, {:bogus}])
      assert length(problems) == 4
    end

    test "a field without required:, a variant's rules, the implicit direction" do
      schema = [
        %{key: "a", type: :integer, range: {1, 2}, default: 1, description: "A."},
        %{
          key: "rows",
          type: :list,
          required: false,
          description: "R.",
          item: %{
            tag: "type",
            variants: [
              %{value: "x", description: "X.", fields: [], rules: [{:one_of, ["nope"]}]}
            ]
          }
        }
      ]

      assert [problem] = Settings.schema_problems(schema)
      assert problem =~ "names nope"

      rule = [{:only_when, "a", direction: [:response]}, {:together, ["direction", "a"]}]
      assert Settings.schema_problems(schema, rule, directional: true) == [problem]
    end

    test "the default editor draws plain fields, source, target and To lists only" do
      assert Settings.drawable?(Throttle.settings_schema())
      refute Settings.drawable?(Rows.settings_schema())
    end
  end

  describe "use Alternera.Plugin, settings: :cast" do
    defp compile(body) do
      Code.compile_string("""
      defmodule Alternera.Plugin.SettingsCastTest.P#{System.unique_integer([:positive])} do
        use Alternera.Plugin, id: "p", name: "P", description: "P.", settings: :cast
        def call(_i, _o, _c), do: {:ok, []}
        def describe(_s), do: "p"
        #{body}
      end
      """)
    end

    test "stops the build without settings_opts/1, or with init/1" do
      assert_raise CompileError, ~r/settings_opts/, fn -> compile("") end

      assert_raise CompileError, ~r/may not define init/, fn ->
        compile("def settings_opts(_), do: {:ok, %{}}\ndef init(s), do: {:ok, s}")
      end
    end

    test "stops the build when the default editor cannot draw the schema" do
      assert_raise CompileError, ~r/default editor cannot draw j/, fn ->
        compile("""
        def settings_opts(_), do: {:ok, %{}}
        def settings_schema, do: [%{key: "j", type: :json, required: false, description: "J."}]
        """)
      end
    end

    test "stops the build on a rule that names no field" do
      assert_raise CompileError, ~r/names nope/, fn ->
        compile("""
        def settings_opts(_), do: {:ok, %{}}
        def settings_rules, do: [{:one_of, ["nope"]}]
        """)
      end
    end

    test "settings: anything else is refused" do
      assert_raise ArgumentError, ~r/settings: is :cast/, fn ->
        Code.compile_string("""
        defmodule Alternera.Plugin.SettingsCastTest.Bad do
          use Alternera.Plugin, id: "p", name: "P", description: "P.", settings: :loose
        end
        """)
      end
    end
  end
end
