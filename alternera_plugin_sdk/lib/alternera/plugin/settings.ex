defmodule Alternera.Plugin.Settings do
  @moduledoc """
  A step's settings checked against the plugin's `settings_schema/0`, so
  the schema is the one declaration of what the settings may hold, and
  `init/1` keeps only what the schema cannot say.

  A plugin opts in with `use Alternera.Plugin, settings: :cast` and writes
  `settings_opts/1` instead of `init/1`: `use` then generates `init/1` and
  `load/1`, which run `cast/3` and hand the result to `settings_opts/1`.

      use Alternera.Plugin, id: "throttle", ..., settings: :cast

      @impl true
      def settings_schema do
        [
          %{key: "calls", type: :integer, required: false, range: {1, 10_000},
            description: "Calls per period."},
          %{key: "per_ms", type: :integer, required: false, range: {1, 3_600_000},
            description: "The period."},
          %{key: "max_wait_ms", type: :integer, required: false, range: {0, 300_000},
            default: 10_000, description: "The longest wait for a turn."}
        ]
      end

      @impl true
      def settings_rules, do: [{:together, ["calls", "per_ms"]}]

      @impl true
      def settings_opts(%Alternera.Plugin.Settings{values: values}),
        do: {:ok, %{calls: values["calls"], per_ms: values["per_ms"], max_wait_ms: values["max_wait_ms"]}}

  ## What `cast/3` checks

  In order, collecting every error rather than stopping at the first:

    * the settings are a map (nil is `%{}`) with string keys;
    * the direction, for a `directional: true` plugin: a field of type
      `:direction`, or the implicit `"direction"` field taking `request`
      or `response` when the schema lists none;
    * no key the schema does not list, at every level that lists `fields`
      (a `:map` field with `additional: true` takes others), besides
      `"target"` beside a To list (`role: :targets`);
    * each field present: its type, and the schema keys that bound it
      (`values` and `aliases`, `range`, `min_length`, `max_length`,
      `pattern`, `trim`, `max_bytes`, `null`, `min_items`, `max_items`,
      `allows`, `kinds`); a location field (`role: :location` or
      `:target`) parses and is one the direction may read or write;
      a To list parses (`Plugin.Targets.parse/4`);
    * each field absent: its `default` is filled in; a `required: true`
      field without one is an error, unless a Configuration step may fill
      it (`Alternera.Plugin.configurable_fields/1`: the runner fails such a
      step `not_configured` when nothing did);
    * the rules: `settings_rules/0` over the top level, and a field's
      `rules:` over its object (`type: :map, fields:`) or each row of its
      list (`item: %{fields: ..., rules: ...}`).

  A value is absent when its key is missing or holds nil (a `:json` field
  with `null: false` refuses an explicit nil), or, for a field a
  Configuration step may fill, when it is empty (`""`, `[]`, `%{}`).

  An `:enum` whose `values` are atoms also takes an atom's name as text
  (`"http2"` as `:http2`), for installation settings read from a file
  (`Alternera.Plugin.Installation`).

  An `:integer` takes a string that is, trimmed, an optional sign and
  digits (`"5"`, `" 404"`, `"-2"`: what a form post stores) as its number;
  a `:number` also a decimal with digits on both sides of its point
  (`"2.5"`). `range` then applies to the number and `values` holds it;
  `raw` keeps the text. Other text (`"5s"`, `"1e3"`, `".5"`, `""`, and
  `"5.0"` for an `:integer`) is refused as before.

  ## Rules

  Each names keys of the object it is given for. A key is set when the
  settings hold a value for it that is not empty (nil, `""`, `[]`, `%{}`),
  or its field has a `default`; a value its own field refuses still counts
  as set, so it gets that one error and no rule's.

    * `{:one_of, keys}` — exactly one is set;
    * `{:at_most_one, keys}` — no two are set;
    * `{:at_least_one, groups}` — one group is set, a group a key or a
      list of keys set together (`[["calls", "per_ms"], "max_concurrent"]`);
    * `{:together, keys}` — all are set or none;
    * `{:requires, key, other}` — `key` is set only with `other` (a key or
      a list of keys);
    * `{:only_when, key, direction: directions}` — `key` is set only on a
      step of one of `directions` (`:request`, `:response`, `:answer`).

  ## Lenient loading

  `load/2` (a `settings: :cast` plugin's `load/1`) prepares stored
  settings that may predate a check. It skips, and names in `skipped`:
  a key the schema no longer lists, an optional top-level value that no
  longer passes its field's checks, and a list row with anything wrong in
  it, a field it lacks or a broken row rule included (the innermost row
  the error is in goes, the others stay; a To list stored as one
  `"target"` loses it). Nothing is taken out of the settings: each round
  re-casts them as stored with the skipped paths left out (`:skip`), so a
  kept row keeps its stored index in `locations`, in errors and in
  `rows/2`, and `raw` is the settings as stored. `skipped` on the cast
  names the paths left out. A row `settings_opts/1` refuses with a
  `SettingError` keyed inside it goes the same way, and the hook runs
  again on the rest (a bounded number of rounds). It still
  refuses: settings that are not an object, a wrong or missing direction,
  a missing required top-level field, a broken top-level rule, and
  whatever else `settings_opts/1` refuses (outside every row, or as a
  plain message); with nothing usable left the step
  is unavailable, as for any `load/1` that refuses.

  ## Errors

  `cast/3` and `errors/2` answer `Alternera.Plugin.SettingError`s, with
  the path, role and rule; `init/2` and `load/2` render them for
  `init/1`'s `{:error, [String.t()]}` (`message/2`).
  """

  alias Alternera.Plugin
  alias Alternera.Plugin.Location
  alias Alternera.Plugin.RowError
  alias Alternera.Plugin.SettingError
  alias Alternera.Plugin.Targets

  defstruct values: %{},
            direction: nil,
            side: nil,
            locations: %{},
            targets: nil,
            raw: nil,
            skipped: [],
            kept_rows: %{}

  @typedoc """
  Settings that passed `cast/3`:

    * `values` — the settings with string keys, defaults filled in for
      absent keys, `trim: true` strings trimmed, enum aliases read as the
      values they stand for;
    * `direction` — the step's direction (`:request`, `:response`,
      `:answer`), nil for a plugin that is not directional;
    * `side` — the side it runs on (`Location.phase_side/1`), or nil;
    * `locations` — each location field parsed (`Location.parse/1`), by
      its path in the settings (`["to"]`, `["values", 0, "from"]`);
    * `targets` — the To rows parsed (`Plugin.Targets.parse/4`) when the
      schema has a To list, else nil;
    * `raw` — the settings as given (as stored, after a lenient load
      too: nothing is taken out of them);
    * `skipped` — the paths a lenient load (`load/2`) left out, `[]`
      otherwise: a key (`["mode"]`) or a list row at its stored index
      (`["properties", 0]`);
    * `kept_rows` — for each list a lenient load left rows out of, by its
      path, the stored indexes of the rows `values` holds, in order. Read
      it through `rows/2`.

  A list in `values` holds only the rows kept, so after a lenient load a
  row's place in it may not be its stored index. Every path the SDK
  gives (`locations`, an error's `key`, the step's template paths) uses
  the stored index; a plugin that names a row by its index walks the list
  with `rows/2`, never `Enum.with_index/1`.
  """
  @type t :: %__MODULE__{
          values: map(),
          direction: :request | :response | :answer | nil,
          side: :request | :response | nil,
          locations: %{SettingError.path() => Location.t()},
          targets: [Targets.row()] | nil,
          raw: term(),
          skipped: [SettingError.path()],
          kept_rows: %{SettingError.path() => [non_neg_integer()]}
        }

  @type rule ::
          {:one_of, [String.t()]}
          | {:at_most_one, [String.t()]}
          | {:at_least_one, [String.t() | [String.t()]]}
          | {:together, [String.t()]}
          | {:requires, String.t(), String.t() | [String.t()]}
          | {:only_when, String.t(), [direction: [:request | :response | :answer]]}

  @rule_names [:one_of, :at_most_one, :at_least_one, :together, :requires, :only_when]
  @roles [:location, :target, :template, :targets]
  @drawable_types [:direction, :enum, :boolean, :integer, :number, :string]

  ## The plugin's side

  @doc "Whether `module` declares `use Alternera.Plugin, settings: :cast`."
  @spec cast?(module()) :: boolean()
  def cast?(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__call__, 0) and
      Map.get(module.__call__(), :settings) == :cast
  end

  @doc """
  `settings` checked against `module`'s schema and rules: `{:ok, t()}` or
  every error found. `settings_opts/1` is not called.
  """
  @spec cast(module(), term(), keyword()) :: {:ok, t()} | {:error, [SettingError.t()]}
  def cast(module, settings, opts \\ []) do
    cast_schema(
      module.settings_schema(),
      without_on_refusal(module, settings),
      Keyword.merge(plugin_opts(module), opts)
    )
  end

  # A refusing plugin's `"on_refusal"` is the call adapter's to check
  # (`Plugin.CallAdapter.init/2`), not the schema's.
  defp without_on_refusal(module, %{} = settings) do
    if function_exported?(module, :__call__, 0) and module.__call__().refuses != %{},
      do: Map.delete(settings, "on_refusal"),
      else: settings
  end

  defp without_on_refusal(_module, settings), do: settings

  defp plugin_opts(module) do
    [
      directional: Map.get(module.__plugin__(), :directional, false) == true,
      rules: rules(module),
      outputs: module.outputs(),
      configurable: Enum.map(Plugin.configurable_fields(module), & &1.key)
    ]
  end

  defp rules(module) do
    if function_exported?(module, :settings_rules, 0), do: module.settings_rules(), else: []
  end

  @doc """
  `settings` checked against a schema with no plugin around it (a host's
  container whose settings a plugin's schema describes). Options:
  `:directional` (default false), `:rules` (the top level's), `:outputs`
  (for a To list) and `:configurable`, the keys whose required check a
  Configuration step's fill stands in for (default: every field not
  `configurable: false` with no role, as `Alternera.Plugin.configurable_fields/1`
  picks them).
  `:skip` takes paths to leave out, as a lenient load does (`load/2`): a
  key is then absent, a list row is not in `values` but every other row
  keeps its stored index (`rows/2`, `kept_rows`, `skipped`).
  """
  @spec cast_schema([Plugin.schema_field()], term(), keyword()) ::
          {:ok, t()} | {:error, [SettingError.t()]}
  def cast_schema(schema, settings, opts \\ []) do
    directional? = Keyword.get(opts, :directional, false)
    fields = with_direction(schema, directional?)

    ctx = %{
      direction: nil,
      locations: %{},
      targets: nil,
      errors: [],
      outputs: Keyword.get(opts, :outputs, []),
      configurable: Keyword.get_lazy(opts, :configurable, fn -> configurable_keys(schema) end),
      # What a lenient load leaves out, by path (`load/2`), and the stored
      # indexes of the rows kept in each list it left rows out of.
      skip: MapSet.new(Keyword.get(opts, :skip, [])),
      kept_rows: %{},
      # The top level as given, defaults filled in, for a variant's `only`
      # (`cast_item/4`).
      top: %{}
    }

    case top(settings) do
      {:ok, map, ctx_errors} ->
        ctx = %{ctx | errors: ctx_errors, top: with_defaults(fields, map)}
        ctx = cast_direction(fields, map, ctx)
        {values, ctx} = cast_object(fields, map, [], ctx, Keyword.get(opts, :rules, []), true)

        case Enum.reverse(ctx.errors) do
          [] ->
            {:ok,
             %__MODULE__{
               values: values,
               direction: ctx.direction,
               side: ctx.direction && Location.phase_side(ctx.direction),
               locations: ctx.locations,
               targets: ctx.targets,
               raw: settings,
               skipped: Enum.sort(MapSet.to_list(ctx.skip)),
               kept_rows: ctx.kept_rows
             }}

          errors ->
            {:error, errors}
        end

      {:error, errors} ->
        {:error, errors}
    end
  end

  @doc """
  What a `settings: :cast` plugin's generated `init/1` does: `cast/3`, then
  the plugin's `settings_opts/1`, with every error rendered (`message/2`).
  """
  @spec init(module(), term()) :: {:ok, term()} | {:error, [String.t()]}
  def init(module, settings) do
    case cast(module, settings) do
      {:ok, cast} -> hook(module, cast)
      {:error, errors} -> {:error, errors}
    end
    |> rendered(module)
  end

  @doc """
  What a `settings: :cast` plugin's generated `load/1` does: `init/2`
  leniently (see "Lenient loading"), `{:ok, opts, skipped}` with each
  skipped entry named.
  """
  @spec load(module(), term()) :: {:ok, term(), [String.t()]} | {:error, [String.t()]}
  def load(module, settings), do: load_round(module, settings, [], [], 5)

  # A round casts leniently, then runs `settings_opts/1`. Errors the hook
  # keys inside a list row skip those rows as the schema's own do, and the
  # round runs again on what is left; any other error of the hook (a plain
  # message, a key outside every row) fails the load. Bounded by `tries`.
  defp load_round(module, settings, skip, skipped, tries) do
    case lenient(module, settings, skip, Enum.reverse(skipped), 5) do
      {:ok, cast, skipped} ->
        case hook(module, cast) do
          {:ok, opts} ->
            {:ok, opts, skipped}

          {:error, errors} ->
            spots =
              errors |> Enum.filter(&in_row?/1) |> Enum.map(&spot(&1, settings)) |> Enum.uniq()

            if tries > 0 and is_map(settings) and Enum.all?(errors, &in_row?/1) and
                 spots -- cast.skipped != [] do
              schema = module.settings_schema()
              more = Enum.map(errors, &("skipped: " <> message(schema, &1)))

              load_round(
                module,
                settings,
                Enum.uniq(cast.skipped ++ spots),
                skipped ++ more,
                tries - 1
              )
            else
              {:error, Enum.map(errors, &message(module, &1))}
            end
        end

      {:error, errors} ->
        {:error, Enum.map(errors, &message(module, &1))}
    end
  end

  defp in_row?(%SettingError{key: key}), do: Enum.any?(key, &is_integer/1)

  @doc """
  Every error `init/1` would refuse `settings` with, as
  `SettingError`s: `cast/3`'s, else `settings_opts/1`'s (a plain message
  it gives becomes an error at `[]`). `[]` when the settings pass. For an
  editor, which shows each at its field.
  """
  @spec errors(module(), term()) :: [SettingError.t()]
  def errors(module, settings) do
    with {:ok, cast} <- cast(module, settings),
         {:ok, _opts} <- hook(module, cast) do
      []
    else
      {:error, errors} -> errors
    end
  end

  defp hook(module, cast) do
    case module.settings_opts(cast) do
      {:ok, opts} ->
        {:ok, opts}

      {:error, []} ->
        {:error, [SettingError.new([], "settings_opts/1 refused the settings")]}

      {:error, errors} when is_list(errors) ->
        {:error, Enum.map(errors, &as_error/1)}

      other ->
        raise ArgumentError,
              "#{inspect(module)}.settings_opts/1 must answer {:ok, opts} or {:error, errors}, " <>
                "not #{Plugin.CallAdapter.shape(other)}"
    end
  end

  defp as_error(%SettingError{} = error), do: error
  defp as_error(message) when is_binary(message), do: SettingError.new([], message)

  defp rendered({:ok, opts}, _module), do: {:ok, opts}
  defp rendered({:error, errors}, module), do: {:error, Enum.map(errors, &message(module, &1))}

  @doc """
  `error` in words as `init/1` gives it: its message, after the row of
  each list it is in, labelled by the list's `item_label` (else its key;
  `To row` for a To list): `"Set value 2: from must be ..."`
  (`Plugin.RowError` reads it back). `schema` is a plugin module or its
  schema.
  """
  @spec message(module() | [Plugin.schema_field()], SettingError.t()) :: String.t()
  def message(module, %SettingError{} = error) when is_atom(module),
    do: message(module.settings_schema(), error)

  def message(schema, %SettingError{key: key, message: text}) when is_list(schema),
    do: prefix(schema, key) <> text

  defp prefix(fields, [key, index | rest]) when is_binary(key) and is_integer(index) do
    field = Enum.find(fields, &(&1.key == key)) || %{key: key}

    label =
      cond do
        is_binary(field[:item_label]) -> field.item_label
        field[:role] == :targets -> "To row"
        true -> key
      end

    "#{label} #{index + 1}: " <> prefix(item_fields(field), rest)
  end

  defp prefix(fields, [key | rest]) when is_binary(key) do
    case Enum.find(fields, &(&1.key == key)) do
      %{fields: inner} when is_list(inner) -> prefix(inner, rest)
      _other -> ""
    end
  end

  defp prefix(_fields, _rest), do: ""

  defp item_fields(%{item: %{fields: fields}}) when is_list(fields), do: fields

  defp item_fields(%{item: %{variants: variants}}),
    do: Enum.flat_map(variants, &Map.get(&1, :fields, []))

  defp item_fields(_field), do: []

  @doc """
  The rows of the list at `path` in `values`, each with its stored index:
  `[{row, index}]`. The index is the row's place in the settings as
  stored, which after a lenient load (`load/2`) that left a row out is not
  its place in `values`. `path` names rows of outer lists by their stored
  index too (`["groups", 2, "items"]`). `[]` when there is no list there.

      for {row, index} <- Settings.rows(cast, ["properties"]) do
        {row["name"], ["properties", index, "value"]}
      end
  """
  @spec rows(t(), SettingError.path()) :: [{term(), non_neg_integer()}]
  def rows(%__MODULE__{values: values, kept_rows: kept_rows}, path) when is_list(path) do
    case at_stored(values, path, [], kept_rows) do
      rows when is_list(rows) ->
        indexes = Map.get_lazy(kept_rows, path, fn -> Enum.to_list(0..(length(rows) - 1)//1) end)
        Enum.zip(rows, indexes)

      _other ->
        []
    end
  end

  defp at_stored(value, [], _at, _kept_rows), do: value

  defp at_stored(%{} = map, [key | rest], at, kept_rows) when is_binary(key),
    do: at_stored(Map.get(map, key), rest, at ++ [key], kept_rows)

  defp at_stored(list, [index | rest], at, kept_rows) when is_list(list) and is_integer(index) do
    place =
      case Map.fetch(kept_rows, at) do
        {:ok, indexes} -> Enum.find_index(indexes, &(&1 == index))
        :error -> index
      end

    if place, do: at_stored(Enum.at(list, place), rest, at ++ [index], kept_rows), else: nil
  end

  defp at_stored(_value, _path, _at, _kept_rows), do: nil

  ## The default editor

  @doc """
  Whether the default step editor (`Alternera.Plugin.Editor.Default`, in
  `alternera_plugin_editor`) can draw every top-level field of `schema`:
  directions, enums, booleans, integers, numbers and strings (templates
  included), a location field keyed `"source"` (`role: :location`) or
  `"target"` (`role: :target`), a To list, and a `:map` with `fields` of
  the plain kinds (drawn as a group). A `json_schema` or
  `api_definition` field, a `:json`, a `:list` or a `:map` of any other kind
  is not.
  """
  @spec drawable?([Plugin.schema_field()]) :: boolean()
  def drawable?(schema) when is_list(schema), do: Enum.all?(schema, &drawable_field?/1)

  defp drawable_field?(%{json_schema: _}), do: false
  defp drawable_field?(%{api_definition: _}), do: false
  defp drawable_field?(%{role: :targets}), do: true
  defp drawable_field?(%{role: :location, key: "source"}), do: true
  defp drawable_field?(%{role: :target, key: "target"}), do: true
  defp drawable_field?(%{role: role}) when role in [:location, :target], do: false

  defp drawable_field?(%{type: :map, fields: fields}) when is_list(fields),
    do:
      Enum.all?(fields, &(Map.get(&1, :role) not in [:location, :target, :targets])) and
        drawable?(fields)

  defp drawable_field?(%{type: type}), do: type in @drawable_types
  defp drawable_field?(_field), do: false

  ## The schema's own problems

  @doc """
  What is wrong with a schema's `cast` keys and rules, as messages: a
  rule that names a key its object does not list or that is not one of
  the rule forms, a `pattern` that does not compile, a `default` its own
  field refuses, at every level (an object's, a row's, a variant's).
  `directional: true` takes the implicit `"direction"` as a top-level key,
  as `cast_schema/3` does. The contract kit checks a `settings: :cast`
  plugin with it.
  """
  @spec schema_problems([Plugin.schema_field()], [rule()], keyword()) :: [String.t()]
  def schema_problems(schema, rules \\ [], opts \\ []) do
    top = with_direction(schema, Keyword.get(opts, :directional, false))

    rule_problems(top, rules, "settings_rules/0") ++
      Enum.flat_map(schema, &field_problems/1) ++
      only_problems(schema, Enum.map(top, & &1.key))
  end

  # A variant's `only`, at any depth: top-level keys, each to a list of
  # the string values it may hold.
  defp only_problems(fields, top_keys) do
    for {name, variant} <- variants_in(fields),
        Map.has_key?(variant, :only),
        problem <-
          only_problem(variant.only, "#{name}'s #{inspect(variant[:value])} only", top_keys),
        do: problem
  end

  defp only_problem(only, label, top_keys) when is_map(only) do
    Enum.flat_map(only, fn {key, allowed} ->
      cond do
        key not in top_keys ->
          ["#{label} names #{inspect(key)}, not a top-level key"]

        not (is_list(allowed) and allowed != [] and Enum.all?(allowed, &is_binary/1)) ->
          ["#{label}: #{key} is a list of the string values it allows"]

        true ->
          []
      end
    end)
  end

  defp only_problem(_only, label, _top_keys),
    do: ["#{label} is a map of top-level keys to the values they allow"]

  defp variants_in(fields) when is_list(fields) do
    Enum.flat_map(fields, fn
      %{item: %{variants: variants}} = field when is_list(variants) ->
        Enum.flat_map(variants, fn variant ->
          [{field.key, variant} | variants_in(Map.get(variant, :fields, []))]
        end)

      %{item: %{fields: inner}} ->
        variants_in(inner)

      %{fields: inner} ->
        variants_in(inner)

      _field ->
        []
    end)
  end

  defp variants_in(_fields), do: []

  defp field_problems(field) do
    List.flatten([
      pattern_problems(field),
      default_problems(field),
      case field do
        %{type: :map, fields: fields} when is_list(fields) ->
          [
            rule_problems(fields, Map.get(field, :rules, []), "#{field.key}'s rules"),
            Enum.flat_map(fields, &field_problems/1)
          ]

        %{item: %{fields: fields} = item} when is_list(fields) ->
          [
            rule_problems(fields, Map.get(item, :rules, []), "#{field.key}'s item rules"),
            Enum.flat_map(fields, &field_problems/1)
          ]

        %{item: %{variants: variants}} when is_list(variants) ->
          for variant <- variants do
            fields = Map.get(variant, :fields, [])

            [
              rule_problems(
                fields,
                Map.get(variant, :rules, []),
                "#{field.key}'s #{inspect(variant[:value])} rules"
              ),
              Enum.flat_map(fields, &field_problems/1)
            ]
          end

        _other ->
          []
      end
    ])
  end

  defp pattern_problems(field) do
    for key <- [:pattern, :key_pattern],
        Map.has_key?(field, key),
        source = Map.fetch!(field, key),
        not (is_binary(source) and match?({:ok, _regex}, Regex.compile(source))),
        do: "#{field.key}: #{key} is a regular expression's source text"
  end

  defp default_problems(%{default: default} = field) do
    field = Map.drop(field, [:default])

    case cast_schema([Map.put(field, :required, true)], %{field.key => default}, configurable: []) do
      {:ok, _cast} -> []
      {:error, _errors} -> ["#{field.key}: its default is not a value it takes"]
    end
  end

  defp default_problems(_field), do: []

  defp rule_problems(fields, rules, where) when is_list(rules) do
    keys = Enum.map(fields, & &1.key)

    Enum.flat_map(rules, fn rule ->
      case rule_keys(rule) do
        {:ok, named} ->
          for key <- named,
              key not in keys,
              do: "#{where}: #{inspect(rule)} names #{key}, not a field"

        :error ->
          [
            "#{where}: #{inspect(rule)} is not a rule (#{Enum.map_join(@rule_names, ", ", &inspect/1)})"
          ]
      end
    end)
  end

  defp rule_problems(_fields, rules, where),
    do: ["#{where}: rules are a list, not #{inspect(rules)}"]

  defp rule_keys({kind, keys}) when kind in [:one_of, :at_most_one, :together] and is_list(keys),
    do: {:ok, keys}

  defp rule_keys({:at_least_one, groups}) when is_list(groups),
    do: {:ok, Enum.flat_map(groups, &List.wrap/1)}

  defp rule_keys({:requires, key, other}) when is_binary(key), do: {:ok, [key | List.wrap(other)]}

  defp rule_keys({:only_when, key, [direction: directions]})
       when is_binary(key) and is_list(directions),
       do: {:ok, [key]}

  defp rule_keys(_rule), do: :error

  ## Casting

  defp top(nil), do: {:ok, %{}, []}

  defp top(%{} = settings) when not is_struct(settings) do
    atom_errors =
      for key <- Map.keys(settings), not is_binary(key) do
        %SettingError{
          key: [],
          rule: :type,
          message: "settings have text keys, not #{inspect(key)}"
        }
      end

    {:ok, Map.filter(settings, fn {key, _value} -> is_binary(key) end), atom_errors}
  end

  defp top(_other),
    do: {:error, [%SettingError{key: [], rule: :object, message: "settings must be an object"}]}

  defp with_direction(schema, true) do
    if Enum.any?(schema, &(&1.key == "direction")),
      do: schema,
      else: [
        %{
          key: "direction",
          type: :direction,
          required: true,
          description: "The step's direction, from its section."
        }
        | schema
      ]
  end

  defp with_direction(schema, _directional?), do: schema

  defp configurable_keys(schema) do
    for field <- schema,
        Map.get(field, :configurable) != false,
        Map.get(field, :role) not in @roles,
        field[:type] != :direction,
        do: field.key
  end

  # The direction goes first: a location field's checks and the
  # `only_when` rules need it.
  defp with_defaults(fields, map) do
    Enum.reduce(fields, map, fn
      %{key: key, default: default}, map ->
        if is_nil(Map.get(map, key)), do: Map.put(map, key, default), else: map

      _field, map ->
        map
    end)
  end

  defp cast_direction(fields, map, ctx) do
    case Enum.find(fields, &(&1[:type] == :direction)) do
      %{key: key} = field ->
        case Map.get(map, key) do
          nil -> ctx
          value -> elem(direction(field, value, [key], ctx), 1)
        end

      nil ->
        ctx
    end
  end

  defp direction(field, value, path, ctx) do
    allows = Map.get(field, :allows, [:request, :response])

    case is_binary(value) && Location.direction(value) do
      {:ok, direction} when is_atom(direction) ->
        if direction in allows,
          do: {:ok, %{ctx | direction: direction}},
          else: {:error, add(ctx, error(ctx, path, field, :direction, direction_text(field)))}

      _other ->
        {:error, add(ctx, error(ctx, path, field, :direction, direction_text(field)))}
    end
  end

  defp cast_object(fields, map, path, ctx, rules, top?) do
    map = Map.reject(map, fn {key, _value} -> MapSet.member?(ctx.skip, path ++ [key]) end)

    known = Enum.map(fields, & &1.key) ++ extra_keys(fields, top?)

    ctx =
      Enum.reduce(Map.keys(map) -- known, ctx, fn key, ctx ->
        add(ctx, %SettingError{
          key: path ++ [key],
          rule: :unknown,
          message: "#{name(path ++ [key])} is not a setting"
        })
      end)

    {values, ctx} =
      Enum.reduce(fields, {Map.take(map, Map.keys(map) -- Enum.map(fields, & &1.key)), ctx}, fn
        field, {values, ctx} -> cast_field(field, map, path, top?, {values, ctx})
      end)

    # A rule asks what was set, so a value its own check refused still
    # counts: the one error is its own, not a rule's as well.
    {values, check_rules(rules, Map.merge(map, values), path, ctx)}
  end

  defp extra_keys(fields, true) do
    if Enum.any?(fields, &(&1[:role] == :targets)), do: ["target"], else: []
  end

  defp extra_keys(_fields, _top?), do: []

  # A To list is parsed from the whole settings, its `"target"` form
  # included, by `Plugin.Targets`.
  defp cast_field(%{role: :targets} = field, map, path, true, {values, ctx}) do
    direction = ctx.direction || :request
    {map, kept, ctx} = without_skipped_rows(map, field.key, path ++ [field.key], ctx)

    case Targets.parse(map, ctx.outputs, direction) do
      {:ok, rows} ->
        values =
          for key <- ["targets", "target"],
              Map.has_key?(map, key),
              reduce: values,
              do: (acc -> Map.put(acc, key, Map.fetch!(map, key)))

        {values, %{ctx | targets: rows}}

      {:error, message} ->
        {key, reason} =
          case RowError.parse(message, "To row") do
            {index, reason} -> {path ++ [field.key, Enum.at(kept, index, index)], reason}
            nil -> {path ++ [field.key], message}
          end

        {values,
         add(ctx, %SettingError{key: key, role: :targets, rule: :targets, message: reason})}
    end
  end

  defp cast_field(field, map, path, top?, {values, ctx}) do
    key = field.key
    at = path ++ [key]
    value = Map.get(map, key)

    absent? =
      not Map.has_key?(map, key) or
        (is_nil(value) and not (field[:type] == :json and field[:null] == false)) or
        (top? and key in ctx.configurable and Plugin.empty_setting?(value))

    cond do
      absent? and Map.has_key?(field, :default) ->
        {Map.put(values, key, field.default), ctx}

      absent? and field[:required] == true and not (top? and key in ctx.configurable) ->
        {values, add(ctx, error(ctx, at, field, :required, "is required"))}

      absent? ->
        {values, ctx}

      true ->
        case cast_value(field, value, at, ctx) do
          {:ok, cast, ctx} -> {Map.put(values, key, cast), ctx}
          {:error, ctx} -> {values, ctx}
        end
    end
  end

  # The rows of the list at `key` a lenient load keeps, each with its
  # stored index; `kept_rows` records them when any was left out.
  defp without_skipped_rows(map, key, at, ctx) do
    case Map.get(map, key) do
      rows when is_list(rows) ->
        {kept, indexes} =
          rows
          |> Enum.with_index()
          |> Enum.reject(fn {_row, index} -> MapSet.member?(ctx.skip, at ++ [index]) end)
          |> Enum.unzip()

        ctx =
          if length(kept) < length(rows),
            do: %{ctx | kept_rows: Map.put(ctx.kept_rows, at, indexes)},
            else: ctx

        {Map.put(map, key, kept), indexes, ctx}

      _other ->
        {map, [], ctx}
    end
  end

  # Read before the other fields (`cast_direction/3`), its error added there.
  defp cast_value(%{type: :direction}, value, _at, ctx) do
    if ctx.direction, do: {:ok, value, ctx}, else: {:error, ctx}
  end

  # The host puts the definition in place of the stored name before
  # `init/1` sees it (`Plugin.schema_field/0`): either is taken.
  defp cast_value(%{api_definition: _}, value, _at, ctx), do: {:ok, value, ctx}

  defp cast_value(%{type: :enum} = field, value, at, ctx) do
    values = Map.get(field, :values, [])
    aliases = Map.get(field, :aliases, %{})

    cond do
      value in values -> {:ok, value, ctx}
      is_binary(value) and is_map_key(aliases, value) -> {:ok, Map.fetch!(aliases, value), ctx}
      (atom = named_atom(values, value)) != nil -> {:ok, atom, ctx}
      true -> fail(ctx, at, field, :enum, "must be #{or_list(values)}")
    end
  end

  defp cast_value(%{type: :integer} = field, value, at, ctx) when is_integer(value),
    do: in_range(field, value, at, ctx, "a whole number")

  # Form posts store numbers as text: a trimmed string of digits, with an
  # optional sign, is read as its number (`values` holds the number, `raw`
  # the text). Nothing else is: not "5s", "5.0", "1e3" or "".
  defp cast_value(%{type: :integer} = field, value, at, ctx) when is_binary(value) do
    case numeral(value, ~r/\A[+-]?[0-9]+\z/) do
      {:ok, number} -> cast_value(field, number, at, ctx)
      :error -> fail(ctx, at, field, :type, "must be #{range_text(field, "a whole number")}")
    end
  end

  defp cast_value(%{type: :integer} = field, _value, at, ctx),
    do: fail(ctx, at, field, :type, "must be #{range_text(field, "a whole number")}")

  defp cast_value(%{type: :number} = field, value, at, ctx) when is_number(value),
    do: in_range(field, value, at, ctx, "a number")

  # As `:integer`, and a decimal with digits on both sides of its point
  # ("2.5" reads as 2.5, "2" as 2); no exponent, no bare point.
  defp cast_value(%{type: :number} = field, value, at, ctx) when is_binary(value) do
    case numeral(value, ~r/\A[+-]?[0-9]+(\.[0-9]+)?\z/) do
      {:ok, number} -> cast_value(field, number, at, ctx)
      :error -> fail(ctx, at, field, :type, "must be #{range_text(field, "a number")}")
    end
  end

  defp cast_value(%{type: :number} = field, _value, at, ctx),
    do: fail(ctx, at, field, :type, "must be #{range_text(field, "a number")}")

  defp cast_value(%{type: :boolean}, value, _at, ctx) when is_boolean(value),
    do: {:ok, value, ctx}

  defp cast_value(%{type: :boolean} = field, _value, at, ctx),
    do: fail(ctx, at, field, :type, "must be true or false")

  defp cast_value(%{type: :string} = field, value, at, ctx) when is_binary(value) do
    value = if field[:trim] == true, do: String.trim(value), else: value
    min = Map.get(field, :min_length)
    max = Map.get(field, :max_length)
    size = byte_size(value)

    cond do
      (is_integer(min) and size < min) or (is_integer(max) and size > max) ->
        fail(ctx, at, field, :length, "must be #{length_text(min, max)}")

      is_binary(field[:pattern]) and not Regex.match?(regex(field.pattern), value) ->
        fail(ctx, at, field, :pattern, "must match #{field.pattern}")

      true ->
        {:ok, value, ctx}
    end
  end

  defp cast_value(%{type: :string} = field, _value, at, ctx),
    do: fail(ctx, at, field, :type, "must be text")

  defp cast_value(%{type: :json} = field, nil, at, ctx),
    do: fail(ctx, at, field, :null, "must not be null")

  defp cast_value(%{type: :json} = field, value, at, ctx) do
    case Jason.encode(value) do
      {:ok, text} ->
        max = Map.get(field, :max_bytes)

        if is_integer(max) and byte_size(text) > max,
          do: fail(ctx, at, field, :bytes, "must be at most #{max} bytes as JSON"),
          else: {:ok, value, ctx}

      {:error, _reason} ->
        fail(ctx, at, field, :type, "must be JSON")
    end
  end

  defp cast_value(%{type: :map, role: role} = field, value, at, ctx)
       when role in [:location, :target],
       do: location(field, value, at, ctx)

  defp cast_value(%{type: :map, fields: fields} = field, %{} = value, at, ctx)
       when is_list(fields) and not is_struct(value) do
    {known, others} =
      if field[:additional] == true,
        do: Map.split(value, Enum.map(fields, & &1.key)),
        else: {value, %{}}

    {values, ctx} = cast_object(fields, known, at, ctx, Map.get(field, :rules, []), false)
    {:ok, Map.merge(others, values), key_pattern(field, others, at, ctx)}
  end

  defp cast_value(%{type: :map} = field, value, at, ctx) do
    if is_map(value) and not is_struct(value),
      do: {:ok, value, key_pattern(field, value, at, ctx)},
      else: fail(ctx, at, field, :type, "must be an object")
  end

  defp cast_value(%{type: :list} = field, value, at, ctx) when is_list(value) do
    {%{"rows" => kept}, indexes, ctx} = without_skipped_rows(%{"rows" => value}, "rows", at, ctx)
    count = length(kept)
    min = Map.get(field, :min_items)
    max = Map.get(field, :max_items)

    if (is_integer(min) and count < min) or (is_integer(max) and count > max) do
      fail(ctx, at, field, :items, "must hold #{items_text(min, max)}")
    else
      # Each row is cast at its stored index, so its locations and errors
      # name the row as stored, whatever a lenient load left out before it.
      {items, ctx} =
        kept
        |> Enum.zip(indexes)
        |> Enum.map_reduce(ctx, fn {item, index}, ctx ->
          cast_item(Map.get(field, :item), item, at ++ [index], ctx)
        end)

      {:ok, items, ctx}
    end
  end

  defp cast_value(%{type: :list} = field, _value, at, ctx),
    do: fail(ctx, at, field, :type, "must be a list")

  # A type `cast` does not know is taken as it is.
  defp cast_value(_field, value, _at, ctx), do: {:ok, value, ctx}

  # An enum of atoms takes their names as text (a file has no atoms):
  # `"http2"` reads as `:http2`, `"true"` as `true`.
  defp named_atom(values, value) when is_binary(value),
    do: Enum.find(values, &(is_atom(&1) and not is_nil(&1) and Atom.to_string(&1) == value))

  defp named_atom(_values, _value), do: nil

  defp numeral(text, form) do
    text = String.trim(text)

    cond do
      not Regex.match?(form, text) -> :error
      String.contains?(text, ".") -> {:ok, elem(Float.parse(text), 0)}
      true -> {:ok, String.to_integer(text)}
    end
  end

  # A map's own keys (`key_pattern`), each refused at its key: the
  # schema says them when the map lists no fields, or takes others.
  defp key_pattern(%{key_pattern: pattern} = field, map, at, ctx) when is_binary(pattern) do
    regex = regex(pattern)

    map
    |> Map.keys()
    |> Enum.reject(&(is_binary(&1) and Regex.match?(regex, &1)))
    |> Enum.sort()
    |> Enum.reduce(ctx, fn key, ctx ->
      add(ctx, %SettingError{
        key: at ++ [key],
        role: Map.get(field, :role),
        rule: :pattern,
        message: "#{name(at)} key #{inspect(key)} must match #{pattern}"
      })
    end)
  end

  defp key_pattern(_field, _map, _at, ctx), do: ctx

  defp cast_item(:string, item, _at, ctx) when is_binary(item), do: {item, ctx}

  defp cast_item(:string, item, at, ctx),
    do: {item, add(ctx, error(ctx, at, %{}, :type, "must be text"))}

  defp cast_item(%{fields: fields} = item_schema, %{} = item, at, ctx)
       when is_list(fields) and not is_struct(item),
       do: cast_object(fields, item, at, ctx, Map.get(item_schema, :rules, []), false)

  defp cast_item(%{tag: tag, variants: variants}, %{} = item, at, ctx) when not is_struct(item) do
    case Enum.find(variants, &(&1.value == tag_text(Map.get(item, tag)))) do
      nil ->
        values = Enum.map(variants, & &1.value)
        {item, add(ctx, error(ctx, at ++ [tag], %{}, :variant, "must be #{or_list(values)}"))}

      variant ->
        ctx = only(variant, tag, at, ctx)

        {values, ctx} =
          cast_object(
            Map.get(variant, :fields, []),
            Map.delete(item, tag),
            at,
            ctx,
            Map.get(variant, :rules, []),
            false
          )

        {Map.put(values, tag, variant.value), ctx}
    end
  end

  defp cast_item(%{} = _schema, item, at, ctx),
    do: {item, add(ctx, error(ctx, at, %{}, :object, "must be an object"))}

  defp cast_item(_schema, item, _at, ctx), do: {item, ctx}

  # A tag is text; Elixir config may write it as an atom (`kind: :http`),
  # which names the variant of the same text.
  defp tag_text(value) when is_atom(value) and value not in [nil, true, false],
    do: Atom.to_string(value)

  defp tag_text(value), do: value

  # A variant's `only`: the top-level keys it names hold one of its values.
  defp only(%{only: only, value: value}, tag, at, ctx) when is_map(only) do
    Enum.reduce(only, ctx, fn {key, allowed}, ctx ->
      # `schema_problems/3` refuses an `only` of another shape; atoms are
      # taken as their strings rather than refusing every row.
      allowed = for one <- List.wrap(allowed), is_binary(one) or is_atom(one), do: to_string(one)

      if Map.get(ctx.top, key) in allowed do
        ctx
      else
        add(ctx, %SettingError{
          key: at ++ [tag],
          rule: :variant,
          message: "#{tag} #{value} is only for a #{key} of #{or_list(allowed)}"
        })
      end
    end)
  end

  defp only(_variant, _tag, _at, ctx), do: ctx

  defp location(field, value, at, ctx) do
    access = if field.role == :target, do: :write, else: :read

    with {:ok, location} <- Location.parse(value),
         :ok <- kind_allowed(field, location),
         :ok <- direction_allowed(location, ctx.direction, access) do
      {:ok, value, %{ctx | locations: Map.put(ctx.locations, at, location)}}
    else
      {:error, reason} ->
        error = %SettingError{
          key: at,
          role: field.role,
          rule: :location,
          message: "#{name(at)}: #{reason}"
        }

        {:error, add(ctx, error)}
    end
  end

  defp kind_allowed(%{kinds: kinds} = _field, %{in: kind} = location) when is_list(kinds) do
    if Enum.any?(kinds, &(to_string(&1) == Atom.to_string(kind))),
      do: :ok,
      else: {:error, "it takes #{or_list(kinds)}, not the #{Location.describe(location)}"}
  end

  defp kind_allowed(_field, _location), do: :ok

  defp direction_allowed(_location, nil, _access), do: :ok

  defp direction_allowed(location, direction, access),
    do: Location.allowed(location, direction, access)

  defp in_range(field, value, at, ctx, what) do
    case Map.get(field, :range) do
      {min, max} when value < min or value > max ->
        fail(ctx, at, field, :range, "must be #{range_text(field, what)}")

      _in_range ->
        {:ok, value, ctx}
    end
  end

  ## Rules

  defp check_rules(rules, values, path, ctx) do
    set? = fn key -> not Plugin.empty_setting?(Map.get(values, key)) end
    Enum.reduce(rules, ctx, &check_rule(&1, set?, path, &2))
  end

  defp check_rule({:one_of, [first | _] = keys}, set?, path, ctx) do
    case Enum.filter(keys, set?) do
      [_one] -> ctx
      [] -> rule_error(ctx, path, first, :one_of, "#{or_list(names(path, keys))} is required")
      [_, second | _] = set -> too_many(ctx, path, second, :one_of, set)
    end
  end

  defp check_rule({:at_most_one, keys}, set?, path, ctx) do
    case Enum.filter(keys, set?) do
      [_, second | _] = set -> too_many(ctx, path, second, :at_most_one, set)
      _none_or_one -> ctx
    end
  end

  defp check_rule({:at_least_one, [first | _] = groups}, set?, path, ctx) do
    if Enum.any?(groups, &Enum.all?(List.wrap(&1), set?)) do
      ctx
    else
      text =
        groups
        |> Enum.map(&Enum.join(names(path, List.wrap(&1)), " with "))
        |> or_list()

      rule_error(ctx, path, hd(List.wrap(first)), :at_least_one, "#{text} is required")
    end
  end

  defp check_rule({:together, keys}, set?, path, ctx) do
    case Enum.split_with(keys, set?) do
      {[], _none} ->
        ctx

      {_all, []} ->
        ctx

      {_some, [missing | _]} ->
        rule_error(ctx, path, missing, :together, "#{and_list(names(path, keys))} go together")
    end
  end

  defp check_rule({:requires, key, other}, set?, path, ctx) do
    others = List.wrap(other)

    if set?.(key) and not Enum.all?(others, set?),
      do:
        rule_error(
          ctx,
          path,
          key,
          :requires,
          "#{name(path ++ [key])} needs #{and_list(names(path, others))}"
        ),
      else: ctx
  end

  defp check_rule({:only_when, key, [direction: directions]}, set?, path, ctx) do
    if set?.(key) and ctx.direction != nil and ctx.direction not in directions,
      do:
        rule_error(
          ctx,
          path,
          key,
          :only_when,
          "#{name(path ++ [key])} is only for a #{or_list(directions)} step"
        ),
      else: ctx
  end

  defp check_rule(rule, _set?, _path, _ctx),
    do: raise(ArgumentError, "not a settings rule: #{inspect(rule)}")

  defp too_many(ctx, path, at, rule, set),
    do: rule_error(ctx, path, at, rule, "#{and_list(names(path, set))} cannot be set together")

  defp rule_error(ctx, path, key, rule, message),
    do: add(ctx, %SettingError{key: path ++ [key], rule: rule, message: message})

  ## Lenient loading

  @unskippable [:object, :required, :direction] ++ @rule_names

  # Each round leaves out, by path, what the last cast refused and may
  # go; the settings themselves are never changed, so a kept row keeps its
  # stored index everywhere (`rows/2`).
  defp lenient(module, settings, skip, skipped, tries) do
    case cast(module, settings, skip: skip) do
      {:ok, cast} ->
        {:ok, cast, Enum.reverse(skipped)}

      {:error, errors} ->
        schema = module.settings_schema()
        {skippable, fatal} = Enum.split_with(errors, &skippable?(&1, schema))
        spots = skippable |> Enum.map(&spot(&1, settings)) |> Enum.uniq()

        if fatal == [] and tries > 0 and is_map(settings) and spots -- skip != [] do
          more = Enum.map(skippable, &("skipped: " <> message(schema, &1)))

          lenient(
            module,
            settings,
            Enum.uniq(skip ++ spots),
            Enum.reverse(more) ++ skipped,
            tries - 1
          )
        else
          {:error, errors}
        end
    end
  end

  # A row goes whatever is wrong in it, a rule of its own or a field it
  # lacks included; only then do the top level's unskippable rules count.
  defp skippable?(%SettingError{key: key} = error, schema) do
    cond do
      Enum.any?(key, &is_integer/1) -> true
      error.rule in @unskippable -> false
      error.rule == :unknown and length(key) == 1 -> true
      true -> optional_field?(key, schema)
    end
  end

  defp optional_field?([key | _], schema) do
    case Enum.find(schema, &(&1.key == key)) do
      %{required: true} -> false
      %{} -> true
      nil -> false
    end
  end

  defp optional_field?([], _schema), do: false

  # What leaving out an error's place means: the innermost row it is in,
  # by its stored path; else its top-level key. A To list stored as its
  # one `"target"` leaves that out.
  defp spot(%SettingError{key: key}, settings) do
    case Enum.find_index(Enum.reverse(key), &is_integer/1) do
      nil ->
        [hd(key)]

      from_end ->
        row = Enum.take(key, length(key) - from_end)

        case row do
          [list, _index] when not is_map_key(settings, list) ->
            if is_map_key(settings, "target"), do: ["target"], else: row

          row ->
            row
        end
    end
  end

  ## Words

  defp fail(ctx, at, field, rule, predicate),
    do: {:error, add(ctx, error(ctx, at, field, rule, predicate))}

  defp error(_ctx, at, field, rule, predicate) do
    %SettingError{
      key: at,
      role: if(is_map(field), do: Map.get(field, :role)),
      rule: rule,
      message: "#{name(at)} #{predicate}"
    }
  end

  defp add(ctx, error), do: %{ctx | errors: [error | ctx.errors]}

  # A field's name within its row: the path after the last list index.
  defp name(path) do
    path
    |> Enum.reverse()
    |> Enum.take_while(&is_binary/1)
    |> Enum.reverse()
    |> case do
      [] -> "the item"
      names -> Enum.join(names, ".")
    end
  end

  defp names(path, keys), do: Enum.map(keys, &name(path ++ [&1]))

  defp direction_text(field),
    do: "must be #{or_list(Map.get(field, :allows, [:request, :response]))}"

  defp range_text(field, what) do
    case Map.get(field, :range) do
      {min, max} -> "#{what} from #{min} to #{max}"
      _none -> what
    end
  end

  defp length_text(min, max) when is_integer(min) and is_integer(max),
    do: "text of #{min} to #{max} bytes"

  defp length_text(min, _max) when is_integer(min), do: "text of at least #{min} bytes"
  defp length_text(_min, max), do: "text of at most #{max} bytes"

  defp items_text(min, max) when is_integer(min) and is_integer(max), do: "#{min} to #{max} items"
  defp items_text(min, _max) when is_integer(min), do: "at least #{min} items"
  defp items_text(_min, max), do: "at most #{max} items"

  defp or_list(items), do: words(items, "or")
  defp and_list(items), do: words(items, "and")

  defp words([], _joint), do: "nothing"
  defp words([one], _joint), do: to_string(one)

  defp words(items, joint) do
    {init, [last]} = Enum.split(Enum.map(items, &to_string/1), -1)
    Enum.join(init, ", ") <> " #{joint} " <> last
  end

  # A schema's pattern is compiled once per node, not per cast.
  defp regex(pattern) do
    key = {__MODULE__, :pattern, pattern}

    case :persistent_term.get(key, nil) do
      nil ->
        regex = Regex.compile!(pattern)
        :persistent_term.put(key, regex)
        regex

      regex ->
        regex
    end
  end
end
