defmodule Alternera.Plugin.Editor.Default do
  @moduledoc """
  The step editor drawn from the plugin's `settings_schema/0`: what a
  `use Alternera.Plugin, settings: :cast` plugin gets when it defines no
  `editor/0` (`Alternera.Plugin.Settings.drawable?/1` says which schemas
  it draws), or names itself (`def editor, do: Alternera.Plugin.Editor.Default`).

  It reads the schema from the `plugin_module` prop, and draws each
  top-level field:

  | Field | Control |
  | --- | --- |
  | `:enum` | a select; a field that is not required or has a `default` offers the default first, which leaves the key out; a required one without a default offers "Choose…" while it is unset |
  | `:boolean` | a checkbox; the `default` (else false) leaves the key out |
  | `:integer`, `:number` | a number input, `range` as min and max, `default` as placeholder, kept as typed when it is not a number (`put_number/3`) so the save names it |
  | `:string` (a `role: :template` too) | a text input (`put_text/3`), `max_length` as `maxlength` |
  | `:direction` | nothing: the section gives it |
  | `role: :location` keyed `"source"`, `role: :target` keyed `"target"` | a `LocationPicker`, offering its `kinds` |
  | `role: :targets` | a `TargetList` of the plugin's `outputs/0` |
  | `:map` with `fields` | a group of the same controls |

  A field's label is its `label`, else its key in words, and its
  `description` the help under it. Its error comes from `setting_errors`
  by key; without keyed errors (a host that passes none yet), from the
  plugin's own `Alternera.Plugin.Settings.errors/2` over the settings
  while `errors` holds a refusal. What no field takes shows above them.

  An editor that draws one field its own way draws the others with
  `field/1`, giving it the same assigns and `phx-target`, and hands the
  `change` event's params to `changed/4`.
  """
  use Alternera.Plugin.Editor

  alias Alternera.Plugin.Editor.LocationPicker
  alias Alternera.Plugin.Editor.RowErrors
  alias Alternera.Plugin.Editor.TargetList
  alias Alternera.Plugin.SettingError
  alias Alternera.Plugin.Settings

  @impl true
  def update(assigns, socket) do
    socket = update_props(socket, assigns)
    module = socket.assigns[:plugin_module]

    schema =
      if module && Code.ensure_loaded?(module) && function_exported?(module, :settings_schema, 0),
        do: module.settings_schema(),
        else: nil

    outputs = if schema && function_exported?(module, :outputs, 0), do: module.outputs(), else: []

    {:ok,
     assign(socket,
       schema: schema,
       outputs: outputs,
       keyed: keyed_errors(module, socket.assigns)
     )}
  end

  # The step's errors by key: the host's, else the plugin's own over the
  # settings while the save refused them.
  defp keyed_errors(_module, %{setting_errors: [_ | _] = errors}), do: errors

  defp keyed_errors(module, %{errors: [_ | _], settings: settings}) when is_atom(module) do
    if module && Settings.cast?(module), do: Settings.errors(module, settings), else: []
  rescue
    # The plugin's own checks failing is no reason to lose the editor.
    _error -> []
  end

  defp keyed_errors(_module, _assigns), do: []

  @impl true
  def render(%{schema: nil} = assigns) do
    ~H"""
    <div id={@id}>
      <.callout kind={:warning}>
        <:title>No settings to draw</:title>
        This step's editor draws its plugin's settings, and the host gave it no plugin.
      </.callout>
    </div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :unplaced, unplaced(assigns))

    ~H"""
    <div id={@id} class="space-y-3">
      <ul :if={@unplaced != []} id={"#{@prefix}-errors"} role="alert" class="space-y-0.5">
        <li :for={text <- @unplaced} class="text-xs font-medium text-red-700 dark:text-red-300">
          {text}
        </li>
      </ul>
      <.field
        :for={field <- @schema}
        field={field}
        path={[field.key]}
        settings={@settings}
        prefix={@prefix}
        setting_errors={@keyed}
        errors={@errors}
        read_only={@read_only}
        side={side(@settings)}
        hints={LocationPicker.hints(assigns[:name_hints] || %{}, assigns[:json_paths] || %{})}
        outputs={@outputs}
        steps_before={assigns[:steps_before] || []}
        target={@myself}
      />
    </div>
    """
  end

  # The errors no field shows: keyed at none of the schema's fields, or
  # all of `errors` when the editor has none by key.
  defp unplaced(%{keyed: [], errors: errors}), do: errors || []

  # The keyed errors no drawn field shows, and every message of `errors`
  # that is not one of the keyed ones in words (`on_refusal`'s, a
  # Configuration-only key's, the host's own checks).
  defp unplaced(%{keyed: keyed, schema: schema, errors: errors}) do
    drawn = for field <- schema, field[:type] != :direction, do: field.key

    unkeyed =
      for %SettingError{key: key} = error <- keyed,
          not match?([first | _] when is_binary(first), key) or hd(key) not in drawn,
          do: error.message

    keyed_words = MapSet.new(keyed, &Settings.message(schema, &1))
    unkeyed ++ Enum.reject(errors || [], &(&1 in keyed_words or &1 in unkeyed))
  end

  @doc """
  One field of a schema and its error, as the default editor draws it.
  The `change` event of its inputs goes to `changed/4`; a location's
  `location`, a To list's `targets`, `add_target` and `remove_target`
  go to `Default`'s own `handle_event/3`, which an editor that draws
  fields with this delegates to (`handle_field_event/3`).
  """
  attr :field, :map, required: true
  attr :path, :list, required: true, doc: "the field's path in the settings, `[key]` at the top"
  attr :settings, :map, required: true, doc: "the step's whole settings"
  attr :prefix, :string, required: true
  attr :target, :any, required: true
  attr :setting_errors, :list, default: []
  attr :errors, :list, default: []
  attr :read_only, :boolean, default: false
  attr :side, :string, default: "request", doc: "the step's direction, for a location"
  attr :hints, :map, default: %{}
  attr :outputs, :list, default: [], doc: "the plugin's `outputs/0`, for a To list"
  attr :steps_before, :list, default: []

  def field(%{field: %{type: :direction}} = assigns), do: ~H""

  def field(%{field: %{role: :targets}} = assigns) do
    ~H"""
    <TargetList.list
      prefix={@prefix}
      rows={TargetList.rows(@settings, @outputs)}
      outputs={@outputs}
      side={@side}
      errors={@errors}
      setting_errors={@setting_errors}
      hints={@hints}
      target={@target}
      input_class="alternera-input-xs w-full"
      select_class="alternera-input-xs"
    />
    """
  end

  def field(%{field: %{role: role, key: key}} = assigns)
      when role in [:location, :target] and key in ["source", "target"] do
    assigns =
      assign(assigns,
        error:
          LocationPicker.error_for(
            assigns.errors,
            assigns.field.key,
            assigns.setting_errors,
            assigns.path
          ),
        kinds: offered_kinds(assigns.field, assigns.side)
      )

    ~H"""
    <div>
      <LocationPicker.grid id={"#{@prefix}-f-#{@field.key}-grid"}>
        <LocationPicker.picker
          prefix={@prefix}
          role={@field.key}
          label={label(@field)}
          side={@side}
          settings={@settings}
          hints={@hints}
          target={@target}
          input_class="alternera-input-xs w-full"
          error={@error}
          errors={@errors}
          kinds={@kinds}
          steps_before={@steps_before}
        />
      </LocationPicker.grid>
      <p class="text-xs text-gray-500 dark:text-gray-400">{@field.description}</p>
    </div>
    """
  end

  def field(%{field: %{type: :map, fields: fields}} = assigns) when is_list(fields) do
    ~H"""
    <fieldset
      id={input_id(@prefix, @path)}
      class="space-y-2 rounded border border-gray-200 p-2 dark:border-gray-700"
    >
      <legend class="px-1 text-xs font-medium text-gray-700 dark:text-gray-300">
        {label(@field)}
      </legend>
      <p class="text-xs text-gray-500 dark:text-gray-400">{@field.description}</p>
      <.field
        :for={inner <- @field.fields}
        field={inner}
        path={@path ++ [inner.key]}
        settings={@settings}
        prefix={@prefix}
        setting_errors={@setting_errors}
        errors={@errors}
        read_only={@read_only}
        side={@side}
        hints={@hints}
        outputs={@outputs}
        steps_before={@steps_before}
        target={@target}
      />
    </fieldset>
    """
  end

  def field(assigns) do
    error = RowErrors.at(assigns.setting_errors, assigns.path)

    assigns =
      assign(assigns,
        id: input_id(assigns.prefix, assigns.path),
        name: input_name(assigns.prefix, assigns.path),
        value: get_in(assigns.settings, assigns.path),
        error: error && RowErrors.field_text(error)
      )

    ~H"""
    <div class="space-y-1">
      <label for={@id} class="block text-xs font-medium text-gray-700 dark:text-gray-300">
        {label(@field)}
      </label>
      <.control
        field={@field}
        id={@id}
        name={@name}
        value={@value}
        error={@error}
        read_only={@read_only}
        target={@target}
      />
      <p
        :if={@error}
        id={@id <> "-error"}
        role="alert"
        class="flex items-start gap-1 text-xs font-medium text-red-700 dark:text-red-300"
      >
        <.icon name="hero-exclamation-circle" class="mt-px h-3.5 w-3.5 shrink-0" />
        {@error}
      </p>
      <p class="text-xs text-gray-500 dark:text-gray-400">{@field.description}</p>
    </div>
    """
  end

  attr :field, :map, required: true
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :value, :any, required: true
  attr :error, :string, default: nil
  attr :read_only, :boolean, default: false
  attr :target, :any, required: true

  defp control(%{field: %{type: :enum}} = assigns) do
    assigns = assign(assigns, :default_option, default_option(assigns.field, assigns.value))

    ~H"""
    <select
      id={@id}
      name={@name}
      phx-change="change"
      phx-target={@target}
      disabled={@read_only}
      aria-invalid={@error && "true"}
      aria-describedby={@error && @id <> "-error"}
      class={["alternera-input-xs", @error && "alternera-input-error"]}
    >
      <option :if={@default_option} value="" selected={is_nil(@value)}>{@default_option}</option>
      <option :for={value <- @field.values} value={value} selected={value == @value}>{value}</option>
      <option :if={@value != nil and @value not in @field.values} value={@value} selected>
        {@value} (not one it takes)
      </option>
    </select>
    """
  end

  defp control(%{field: %{type: :boolean}} = assigns) do
    assigns =
      assign(
        assigns,
        :checked,
        if(is_nil(assigns.value),
          do: Map.get(assigns.field, :default, false),
          else: assigns.value
        )
      )

    ~H"""
    <span>
      <input type="hidden" name={@name} value="false" />
      <input
        type="checkbox"
        id={@id}
        name={@name}
        value="true"
        checked={@checked == true}
        phx-change="change"
        phx-target={@target}
        disabled={@read_only}
        aria-invalid={@error && "true"}
        class="alternera-checkbox"
      />
    </span>
    """
  end

  defp control(%{field: %{type: type}} = assigns) when type in [:integer, :number] do
    {min, max} = Map.get(assigns.field, :range, {nil, nil})
    assigns = assign(assigns, min: min, max: max)

    ~H"""
    <input
      type="number"
      id={@id}
      name={@name}
      value={@value}
      min={@min}
      max={@max}
      step={if @field.type == :integer, do: "1", else: "any"}
      placeholder={placeholder(@field)}
      phx-change="change"
      phx-debounce="300"
      phx-target={@target}
      disabled={@read_only}
      aria-invalid={@error && "true"}
      aria-describedby={@error && @id <> "-error"}
      class={["alternera-input-xs w-40", @error && "alternera-input-error"]}
    />
    """
  end

  defp control(assigns) do
    ~H"""
    <input
      type="text"
      id={@id}
      name={@name}
      value={@value}
      maxlength={Map.get(@field, :max_length)}
      placeholder={placeholder(@field)}
      phx-change="change"
      phx-debounce="300"
      phx-target={@target}
      disabled={@read_only}
      autocomplete="off"
      aria-invalid={@error && "true"}
      aria-describedby={@error && @id <> "-error"}
      class={[
        "alternera-input-xs w-full",
        Map.get(@field, :role) == :template && "font-mono",
        @error && "alternera-input-error"
      ]}
    />
    """
  end

  defp default_option(%{default: default}, _value), do: "Default (#{default})"
  defp default_option(%{required: false}, _value), do: "Not set"
  # A required enum with nothing stored yet: a first value shown as chosen
  # would be one the settings do not hold, and picking it would send nothing.
  defp default_option(_field, nil), do: "Choose…"
  defp default_option(_field, _value), do: nil

  defp placeholder(%{default: default}), do: to_string(default)
  defp placeholder(_field), do: nil

  @doc "A field's label: its `label`, else its key in words."
  @spec label(map()) :: String.t()
  def label(%{label: label}) when is_binary(label), do: label

  def label(%{key: key}),
    do: key |> String.replace(["_", "-"], " ") |> RowErrors.capitalize()

  # The kinds a location field offers: those its side allows, narrowed to
  # its `kinds` when it lists some.
  defp offered_kinds(%{kinds: kinds} = field, side) when is_list(kinds) do
    names = Enum.map(kinds, &to_string/1)
    Enum.filter(LocationPicker.kinds(field.key, side), fn {kind, _label} -> kind in names end)
  end

  defp offered_kinds(_field, _side), do: nil

  defp side(settings) do
    case Map.get(settings, "direction") do
      side when side in ["request", "response", "answer"] -> side
      _none -> "request"
    end
  end

  # A field's input: `<prefix>-f[key][inner]`, so the params of its
  # change name its path (`changed/4`).
  defp input_name(prefix, path), do: "#{prefix}-f" <> Enum.map_join(path, &"[#{&1}]")
  defp input_id(prefix, path), do: "#{prefix}-f-" <> Enum.join(path, "-")

  @doc """
  The settings after a `change` event of a `field/1` input: `{:ok,
  settings}` with the field the input names stored as its type takes it
  (left out when blank or set back to its default), `:error` when the
  event is not a field's.
  """
  @spec changed(map(), String.t(), map(), [map()]) :: {:ok, map()} | :error
  def changed(%{"_target" => [root | path]} = params, prefix, settings, schema)
      when path != [] do
    with true <- root == "#{prefix}-f",
         %{} = field <- field_at(schema, path),
         {:ok, value} <- fetch_in(params, [root | path]) do
      {:ok, put_value(settings, path, field, value)}
    else
      _ -> :error
    end
  end

  def changed(_params, _prefix, _settings, _schema), do: :error

  defp field_at(fields, [key]), do: Enum.find(fields, &(&1.key == key))

  defp field_at(fields, [key | rest]) do
    case Enum.find(fields, &(&1.key == key)) do
      %{fields: inner} when is_list(inner) -> field_at(inner, rest)
      _other -> nil
    end
  end

  defp fetch_in(params, path) do
    case get_in(params, path) do
      nil -> :error
      value -> {:ok, value}
    end
  end

  # What leaving a key out means: its `default`, false for a boolean.
  defp default(%{type: :boolean} = field), do: Map.get(field, :default, false)
  defp default(field), do: Map.get(field, :default)

  defp put_value(settings, [key], field, value) do
    case typed(field, value) do
      :absent ->
        Map.delete(settings, key)

      {:ok, typed} ->
        if typed == default(field),
          do: Map.delete(settings, key),
          else: Map.put(settings, key, typed)
    end
  end

  defp put_value(settings, [key | rest], field, value) do
    inner = put_value(get_map(settings, key), rest, field, value)
    if inner == %{}, do: Map.delete(settings, key), else: Map.put(settings, key, inner)
  end

  defp get_map(settings, key) do
    case Map.get(settings, key) do
      %{} = map -> map
      _other -> %{}
    end
  end

  defp typed(_field, ""), do: :absent
  defp typed(%{type: :boolean}, value) when is_binary(value), do: {:ok, value == "true"}

  defp typed(%{type: :integer}, value) when is_binary(value) do
    case put_number(%{}, "v", value) do
      %{"v" => number} -> {:ok, number}
      %{} -> :absent
    end
  end

  defp typed(%{type: :number}, value) when is_binary(value) do
    typed_text = String.trim(value)

    case Float.parse(typed_text) do
      {number, ""} ->
        {:ok,
         if(number == trunc(number) and not String.contains?(typed_text, "."),
           do: trunc(number),
           else: number
         )}

      _other ->
        if typed_text == "", do: :absent, else: {:ok, typed_text}
    end
  end

  defp typed(%{type: :string}, value) when is_binary(value) do
    case put_text(%{}, "v", value) do
      %{"v" => text} -> {:ok, text}
      %{} -> :absent
    end
  end

  defp typed(_field, value), do: {:ok, value}

  @impl true
  def handle_event(event, params, socket) do
    case handle_field_event(event, params, socket.assigns) do
      {:ok, settings} -> {:noreply, put_settings(socket, settings)}
      :error -> {:noreply, socket}
    end
  end

  @doc """
  The settings after an event of a `field/1` (`change`, `location`,
  `targets`, `add_target`, `remove_target`), from the editor's assigns
  (`settings`, `prefix`, and the plugin's `schema` and `outputs`, which
  `Default` assigns from `plugin_module`): `{:ok, settings}`, or `:error`
  for an event that is not one of these.
  """
  @spec handle_field_event(String.t(), map(), map()) :: {:ok, map()} | :error
  def handle_field_event("change", params, assigns),
    do: changed(params, assigns.prefix, assigns.settings, assigns.schema)

  def handle_field_event("location", params, assigns),
    do: LocationPicker.changed(params, assigns.prefix, assigns.settings, side(assigns.settings))

  def handle_field_event("targets", params, assigns) do
    rows = TargetList.rows(assigns.settings, assigns.outputs)

    with {:ok, rows} <-
           TargetList.changed(
             params,
             assigns.prefix,
             rows,
             side(assigns.settings),
             assigns.outputs
           ) do
      {:ok, put_rows(assigns.settings, rows)}
    end
  end

  def handle_field_event("add_target", _params, assigns) do
    rows = TargetList.rows(assigns.settings, assigns.outputs)
    {:ok, put_rows(assigns.settings, TargetList.add(rows, assigns.outputs))}
  end

  def handle_field_event("remove_target", %{"row" => at}, assigns) do
    rows = TargetList.rows(assigns.settings, assigns.outputs)

    with {:ok, rows} <- TargetList.remove(rows, at) do
      {:ok, put_rows(assigns.settings, rows)}
    end
  end

  def handle_field_event(_event, _params, _assigns), do: :error

  # A To list is stored as `"targets"`; the single `"target"` it may have
  # been stored as goes.
  defp put_rows(settings, rows), do: settings |> Map.delete("target") |> Map.put("targets", rows)
end
