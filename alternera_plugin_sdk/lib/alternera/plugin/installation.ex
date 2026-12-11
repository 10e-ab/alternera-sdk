defmodule Alternera.Plugin.Installation do
  @moduledoc """
  A package's installation settings: what the process needs to start, or
  what belongs to the machine it runs on (a host's root and pool, a cache
  directory, a limit, a reference to a secret), as opposed to a step's
  settings, which a pipeline holds.

  A package declares their shape with `installation_schema/0`, in the
  schema language step settings use (`t:Alternera.Plugin.schema_field/0`).
  A plugin defines it as an optional callback of `Alternera.Plugin`; a
  package that holds settings but is not a plugin (a runtime other
  plugins share) defines it on a module of its own with
  `@behaviour Alternera.Plugin.Installation`, and names that module in its
  application environment under `:installation_schema`:

      # mix.exs
      def application, do: [env: [installation_schema: MyRuntime.Installation]]

      defmodule MyRuntime.Installation do
        @behaviour Alternera.Plugin.Installation

        @impl true
        def installation_schema do
          [
            %{key: "cache_dir", type: :string, required: false,
              description: "Where compiled modules are kept."},
            %{key: "token", type: :string, required: false, secret: true,
              description: "The registry's token."}
          ]
        end
      end

  The host reads the installation's settings (a file, environment
  variables), checks each package's section with `check/3`, and puts the
  values it answers into the package's application environment before
  the package starts, so the package reads them with
  `Application.get_env/3` as it would read any configuration. A package
  without a schema takes no section.

  ## What `check/3` takes and gives

  A section is a keyword list or a map, its keys atoms or strings, at any
  depth: what Elixir config holds (`[hosts: [%{name: "erp"}]]`) and what
  a YAML file holds (`%{"hosts" => [%{"name" => "erp"}]}`) both pass.
  It is checked with `Alternera.Plugin.Settings.cast_schema/3`, every
  error collected, and every field is strict: an empty string is a
  value, not an absent one, and a `required: true` field must be there.

  An `:enum` whose `values` are atoms takes their names as text, since a
  file has no atoms: `protocol: http2` reads as `:http2`. Booleans are
  atoms too, so `values: [false, true, :watch]` takes `true` and
  `"watch"`. A list's variant tag stays text; an atom there
  (`kind: :http`) names the variant of the same text. An object that
  names a key twice, once as an atom and once as text, is an error.

  The values come back as the application environment holds them: a
  keyword list at the top, and each object a map with atom keys for the
  fields its schema lists. The keys of a `:map` the schema does not
  describe (no `fields`, or those `additional: true` takes beyond them)
  stay strings, whichever way they came in, because they are data (a
  host's environment variables), not names the package's code knows.

  ## Secrets

  A field marked `secret: true` holds a credential: a `:string`, or a
  `:map` without `fields` whose every value is one (a host's secret
  environment variables, keys in view). Its value is never shown or
  logged: `mask/2` replaces it for display, and the errors
  `check/3` gives name the path and the rule, never the value. How a
  secret is written in the installation's file (a reference to an
  environment variable or a file the host resolves as it reads the file)
  is the host's; `secret_paths/2` tells it which values must have come
  from a reference.
  """

  alias Alternera.Plugin
  alias Alternera.Plugin.SettingError
  alias Alternera.Plugin.Settings

  @doc "The shape of the package's installation settings."
  @callback installation_schema() :: [Plugin.schema_field()]

  @typedoc "A key path into a section: keys and list indexes, outermost first."
  @type path :: [String.t() | non_neg_integer()]

  @typedoc "An error `check/3` found: where (`path_text/1`) and what."
  @type error :: %{path: path(), message: String.t()}

  @mask "********"

  @doc """
  `module`'s installation schema: its `installation_schema/0`, or nil when
  it defines none.
  """
  @spec schema(module()) :: [Plugin.schema_field()] | nil
  def schema(module) when is_atom(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :installation_schema, 0),
      do: module.installation_schema()
  end

  @doc """
  The installation schema `app` declares: the module its application
  environment names under `:installation_schema`, else the one of
  `modules` (its plugins) that defines `installation_schema/0`. nil when
  neither does. Raises when more than one of `modules` declares one: a
  package has one section, so one schema.
  """
  @spec schema_for_app(atom(), [module()]) :: [Plugin.schema_field()] | nil
  def schema_for_app(app, modules \\ []) when is_atom(app) and is_list(modules) do
    case Application.get_env(app, :installation_schema) do
      module when is_atom(module) and module not in [nil, false] ->
        schema(module) ||
          raise ArgumentError,
                "#{inspect(app)} names #{inspect(module)} as its :installation_schema, " <>
                  "which defines no installation_schema/0"

      none when none in [nil, false] ->
        case Enum.filter(modules, &schema/1) do
          [] ->
            nil

          [module] ->
            schema(module)

          several ->
            raise ArgumentError,
                  "#{inspect(app)} has more than one plugin with an installation_schema/0 " <>
                    "(#{Enum.map_join(several, ", ", &inspect/1)}): name one module under " <>
                    ":installation_schema in its application environment"
        end
    end
  end

  @doc """
  `section` checked against `schema`: `{:ok, env}`, the values as the
  application environment holds them (see "What `check/3` takes and
  gives"), or `{:error, errors}` with every error found, each with its
  path. `opts`: `:rules`, the rules over the top level
  (`Alternera.Plugin.Settings`, "Rules").
  """
  @spec check([Plugin.schema_field()], term(), keyword()) ::
          {:ok, keyword()} | {:error, [error()]}
  def check(schema, section, opts \\ []) when is_list(schema) do
    with :ok <- no_twice_named(section, []),
         {:ok, map} <- section_map(section),
         {:ok, cast} <-
           Settings.cast_schema(schema, map,
             rules: Keyword.get(opts, :rules, []),
             configurable: []
           ) do
      {:ok, Enum.map(schema_order(schema, cast.values), &atomized_pair(&1, schema))}
    else
      {:error, errors} -> {:error, Enum.map(errors, &error/1)}
    end
  end

  @doc """
  A path as the installation's file names it: `hosts[0].pool.max`.
  """
  @spec path_text(path()) :: String.t()
  def path_text(path) when is_list(path) do
    Enum.reduce(path, "", fn
      index, acc when is_integer(index) -> acc <> "[#{index}]"
      key, "" -> to_string(key)
      key, acc -> acc <> "." <> to_string(key)
    end)
  end

  @doc """
  An error in one line, after `prefix` (the section's name, or `""`):
  `"alternera_plugin_camel.hosts[0].pool.max must be a whole number from
  1 to 64"`.
  """
  @spec error_text(String.t(), error()) :: String.t()
  def error_text(prefix, %{path: path, message: message}) do
    case {prefix, path_text(path)} do
      {"", ""} -> message
      {"", at} -> at <> " " <> message
      {prefix, ""} -> prefix <> " " <> message
      {prefix, at} -> prefix <> "." <> at <> " " <> message
    end
  end

  @doc """
  The paths of the values `values` holds in fields `schema` marks
  `secret: true`, at any depth. `values` is a section as `check/3` takes
  or gives it.
  """
  @spec secret_paths([Plugin.schema_field()], term()) :: [path()]
  def secret_paths(schema, values) when is_list(schema) do
    case section_map(values) do
      {:ok, map} -> object_secrets(schema, map, [])
      {:error, _errors} -> []
    end
  end

  @doc """
  `values` with the value of every `secret: true` field replaced by
  `"#{@mask}"`, for a page or a log line. Keys keep their form.
  """
  @spec mask([Plugin.schema_field()], term()) :: term()
  def mask(schema, values) when is_list(schema) do
    Enum.reduce(secret_paths(schema, values), values, &put_masked(&2, &1))
  end

  @doc """
  What is wrong with an installation schema itself, as messages:
  `Settings.schema_problems/3`'s, and a `secret: true` on a field that is
  neither a `:string` nor a `:map` without `fields`. The contract kit checks a plugin's with it.
  """
  @spec schema_problems([Plugin.schema_field()]) :: [String.t()]
  def schema_problems(schema) when is_list(schema) do
    Settings.schema_problems(schema) ++ secret_problems(schema)
  end

  ## Reading a section

  defp section_map(nil), do: {:ok, %{}}

  defp section_map(section)
       when is_list(section) or (is_map(section) and not is_struct(section)) do
    case stringify(section) do
      %{} = map ->
        {:ok, map}

      [] ->
        {:ok, %{}}

      _other ->
        {:error, [%SettingError{key: [], rule: :object, message: "must be an object"}]}
    end
  end

  defp section_map(_other),
    do: {:error, [%SettingError{key: [], rule: :object, message: "must be an object"}]}

  # An object that names a key twice, once as an atom and once as text
  # (`%{:token => …, "token" => …}`), would lose one of them to `stringify/1`.
  defp no_twice_named(value, at) do
    case twice_named(value, at) do
      [] ->
        :ok

      paths ->
        {:error,
         Enum.map(paths, &%SettingError{key: &1, rule: :object, message: "is named twice"})}
    end
  end

  defp twice_named(%{} = map, at) when not is_struct(map) do
    {texts, _seen} =
      Enum.reduce(map, {[], MapSet.new()}, fn {key, _value}, {twice, seen} ->
        text = key_text(key)

        if MapSet.member?(seen, text),
          do: {[at ++ [text] | twice], seen},
          else: {twice, MapSet.put(seen, text)}
      end)

    Enum.uniq(texts) ++
      Enum.flat_map(map, fn {key, value} -> twice_named(value, at ++ [key_text(key)]) end)
  end

  defp twice_named([{key, _value} | _rest] = list, at) when is_atom(key) do
    if Keyword.keyword?(list),
      do:
        list
        |> Enum.reverse()
        |> Map.new()
        |> twice_named(at)
        |> Kernel.++(keyword_twice(list, at)),
      else: list_twice(list, at)
  end

  defp twice_named(list, at) when is_list(list), do: list_twice(list, at)
  defp twice_named(_value, _at), do: []

  defp list_twice(list, at),
    do:
      list
      |> Enum.with_index()
      |> Enum.flat_map(fn {value, index} -> twice_named(value, at ++ [index]) end)

  defp keyword_twice(list, at) do
    keys = Keyword.keys(list)

    keys
    |> Enum.frequencies()
    |> Enum.filter(fn {_key, n} -> n > 1 end)
    |> Enum.map(fn {key, _n} -> at ++ [Atom.to_string(key)] end)
  end

  # Keys to strings at every depth; a keyword list is an object.
  defp stringify(%{} = map) when not is_struct(map),
    do: Map.new(map, fn {key, value} -> {key_text(key), stringify(value)} end)

  defp stringify([{key, _value} | _rest] = list) when is_atom(key) do
    if Keyword.keyword?(list),
      do: Map.new(list, fn {key, value} -> {Atom.to_string(key), stringify(value)} end),
      else: Enum.map(list, &stringify/1)
  end

  defp stringify(list) when is_list(list), do: Enum.map(list, &stringify/1)
  defp stringify(value), do: value

  defp key_text(key) when is_atom(key), do: Atom.to_string(key)
  defp key_text(key), do: key

  ## Giving the values back

  defp schema_order(schema, values) do
    for %{key: key} <- schema, Map.has_key?(values, key), do: {key, Map.fetch!(values, key)}
  end

  defp atomized_pair({key, value}, fields) do
    field = Enum.find(fields, &(&1.key == key))
    {String.to_atom(key), atomized(field, value)}
  end

  # Keys `additional: true` takes beyond the fields stay as they are.
  defp atomized(%{type: :map, fields: fields}, %{} = value) when is_list(fields),
    do: row(value, fields)

  defp atomized(%{type: :list, item: %{fields: fields}}, rows) when is_list(rows),
    do: Enum.map(rows, &row(&1, fields))

  defp atomized(%{type: :list, item: %{tag: tag, variants: variants}}, rows) when is_list(rows) do
    Enum.map(rows, fn
      %{} = row ->
        fields =
          case find_variant(variants, Map.get(row, tag)) do
            nil -> []
            variant -> Map.get(variant, :fields, [])
          end

        row(row, [%{key: tag, type: :string} | fields])

      other ->
        other
    end)
  end

  defp atomized(_field, value), do: value

  defp row(%{} = row, fields) do
    declared = Enum.map(fields, & &1.key)
    {known, others} = Map.split(row, declared)
    Map.merge(others, Map.new(known, &atomized_pair(&1, fields)))
  end

  defp row(other, _fields), do: other

  ## Secrets

  defp object_secrets(fields, %{} = map, at) do
    Enum.flat_map(fields, fn field ->
      key = field.key

      case Map.fetch(map, key) do
        {:ok, nil} -> []
        {:ok, value} -> field_secrets(field, value, at ++ [key])
        :error -> []
      end
    end)
  end

  defp object_secrets(_fields, _value, _at), do: []

  # A secret map (a host's environment) keeps its keys in view.
  defp field_secrets(%{secret: true, type: :map}, %{} = value, at),
    do: Enum.map(Map.keys(value), &(at ++ [&1]))

  defp field_secrets(%{secret: true}, _value, at), do: [at]

  defp field_secrets(%{type: :map, fields: fields}, %{} = value, at) when is_list(fields),
    do: object_secrets(fields, value, at)

  defp field_secrets(%{type: :list, item: %{fields: fields}}, rows, at) when is_list(rows) do
    rows
    |> Enum.with_index()
    |> Enum.flat_map(fn {row, index} -> object_secrets(fields, row, at ++ [index]) end)
  end

  defp field_secrets(%{type: :list, item: %{tag: tag, variants: variants}}, rows, at)
       when is_list(rows) do
    rows
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {%{} = row, index} ->
        # A row whose tag names no variant is masked by every variant's
        # secrets: it is the row a log of a refused section shows.
        fields =
          case find_variant(variants, Map.get(row, tag)) do
            nil -> Enum.flat_map(variants, &Map.get(&1, :fields, []))
            variant -> Map.get(variant, :fields, [])
          end

        fields |> object_secrets(row, at ++ [index]) |> Enum.uniq()

      _other ->
        []
    end)
  end

  defp field_secrets(_field, _value, _at), do: []

  # A tag written as an atom (Elixir config) names the variant of its text.
  defp find_variant(variants, value) when is_atom(value) and value not in [nil, true, false],
    do: find_variant(variants, Atom.to_string(value))

  defp find_variant(variants, value), do: Enum.find(variants, &(&1.value == value))

  defp put_masked(values, [index | rest]) when is_list(values) and is_integer(index),
    do: List.update_at(values, index, &put_masked(&1, rest))

  defp put_masked(values, [key | rest]) when is_list(values) and is_binary(key) do
    atom = keyword_key(values, key)
    if atom, do: Keyword.update!(values, atom, &put_masked(&1, rest)), else: values
  end

  defp put_masked(%{} = values, [key | rest]) when is_binary(key) do
    cond do
      Map.has_key?(values, key) ->
        Map.update!(values, key, &put_masked(&1, rest))

      (atom = map_atom_key(values, key)) != nil ->
        Map.update!(values, atom, &put_masked(&1, rest))

      true ->
        values
    end
  end

  defp put_masked(_value, []), do: @mask
  defp put_masked(values, _path), do: values

  defp keyword_key(list, key),
    do: Enum.find_value(list, fn {atom, _v} -> if Atom.to_string(atom) == key, do: atom end)

  defp map_atom_key(map, key),
    do: Enum.find(Map.keys(map), &(is_atom(&1) and Atom.to_string(&1) == key))

  defp secret_problems(fields) do
    Enum.flat_map(fields, fn field ->
      own =
        if field[:secret] == true and
             not (field[:type] == :string or
                    (field[:type] == :map and not is_list(field[:fields]))),
           do: ["#{field.key}: secret: true is for a :string field or a :map without fields"],
           else: []

      inner =
        case field do
          %{fields: inner} when is_list(inner) ->
            secret_problems(inner)

          %{item: %{fields: inner}} when is_list(inner) ->
            secret_problems(inner)

          %{item: %{variants: variants}} ->
            Enum.flat_map(variants, &secret_problems(Map.get(&1, :fields, [])))

          _other ->
            []
        end

      own ++ inner
    end)
  end

  ## Errors

  # The message without the field's name `Settings` puts first: the path
  # names it whole.
  defp error(%SettingError{key: key, message: message}) do
    name =
      key |> Enum.reverse() |> Enum.take_while(&is_binary/1) |> Enum.reverse() |> Enum.join(".")

    message =
      cond do
        name != "" and String.starts_with?(message, name <> " ") ->
          String.replace_prefix(message, name <> " ", "")

        # A list item has no name of its own: `Settings` says "the item".
        name == "" and String.starts_with?(message, "the item ") ->
          String.replace_prefix(message, "the item ", "")

        true ->
          message
      end

    %{path: key, message: message}
  end
end
