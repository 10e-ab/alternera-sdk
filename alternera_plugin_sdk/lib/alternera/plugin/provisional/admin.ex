defmodule Alternera.Plugin.Provisional.Admin do
  @moduledoc """
  Provisional: added for the Elixir step, and a change to it needs a changelog
  line but no new major (the repository's `CHANGELOG.md`). The namespace has
  nothing to do with the context's `:provisional?` key.

  What a plugin shows whoever administers the installation, beyond its
  installation settings and its switch: a panel of its own on the host's
  page of plugins, for what the plugin holds for the whole installation
  (files it loaded, a cache, a connection) and what can be done with it.
  The callback is optional. A plugin that does not export it has no panel.

  The panel is a LiveComponent. The SDK only names the module, as it does
  for a step editor: `Alternera.Plugin.Editor.AdminPanel` documents what
  the panel gets and what it builds on, and needs `alternera_plugin_editor`.

  The host shows a panel for the installation only, never for one tenant,
  and to a user who may see the page of plugins. Whether that user may
  change anything is the panel's `read_only` prop; the plugin trusts it and
  checks nothing of its own.

  ## What a panel may read

  A panel often has to say which pipelines something of the plugin's
  touches. The host gives it the plugin's own steps for that, as the
  pipelines hold them (`t:holding/0`), through
  `Alternera.Plugin.Editor.AdminPanel.held_steps/1`: every tenant's, with
  their settings as stored. That is more than a step editor sees, which is
  one tenant's; it is the installation's administrator who looks at it, and
  a panel shows of it what that reader needs (a pipeline's and a tenant's
  name), not the settings themselves.
  """

  require Logger

  @typedoc """
  A pipeline that holds steps of the plugin, with its tenant. The tenant's
  name and slug are nil where the host knows neither.
  """
  @type pipeline :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          required(:tenant_id) => String.t(),
          required(:tenant_name) => String.t() | nil,
          required(:tenant_slug) => String.t() | nil
        }

  @typedoc """
  A step of the plugin as a pipeline holds it: the step's id, nil before it
  has one, its settings with string keys, as stored, and the revision it is
  of. `:stored` is the pipeline as last saved; `:released` is the revision
  that runs in its place, for a pipeline whose released revision is an
  earlier one.
  """
  @type held_step :: %{
          required(:id) => String.t() | nil,
          required(:settings) => map(),
          required(:revision) => :stored | :released
        }

  @typedoc """
  A pipeline and the plugin's steps in it. A pipeline whose released
  revision is not the stored one lists the steps of both, so a step that is
  in both is there twice.
  """
  @type holding :: %{required(:pipeline) => pipeline(), required(:steps) => [held_step()]}

  @typedoc """
  What a host gives a panel as its `steps` prop: a function of the
  plugin's id that answers the plugin's steps in every pipeline, sorted as
  the host lists pipelines, or `{:error, reason}` when it could not read
  them, which it has logged. A panel calls it through
  `Alternera.Plugin.Editor.AdminPanel.held_steps/1`. A host gives the same
  function on every render (a capture, not a closure made anew), so that
  the panel is not told of a change there is none of.
  """
  @type steps :: (plugin_id :: String.t() -> {:ok, [holding()]} | {:error, term()})

  @doc """
  The plugin's panel: a LiveComponent module
  (`Alternera.Plugin.Editor.AdminPanel`). A constant: the host reads it
  each time it draws its page of plugins.
  """
  @callback admin_panel() :: module()

  @optional_callbacks admin_panel: 0

  @doc """
  `plugin`'s panel, or nil for a plugin without one. A panel that is not
  what the callback promises (`problems/1`), and a callback that raises,
  throws or exits, is logged and nil, so a plugin with a broken panel is
  listed and can be turned off like any other. It never raises: a host
  calls it as it draws the page the plugin is turned off on.
  """
  @spec panel(module()) :: module() | nil
  def panel(plugin) when is_atom(plugin) do
    case read(plugin) do
      :none ->
        nil

      {:ok, module} ->
        module

      {:error, problem} ->
        Logger.error("#{inspect(plugin)}: no admin panel is shown: #{problem}")
        nil
    end
  end

  @doc """
  What is wrong with `plugin`'s `admin_panel/0`, as messages; `[]` for a
  plugin that defines none or names a LiveComponent that can be loaded.
  """
  @spec problems(module()) :: [String.t()]
  def problems(plugin) when is_atom(plugin) do
    case read(plugin) do
      {:error, problem} -> [problem]
      _none_or_ok -> []
    end
  end

  defp read(plugin) do
    if Code.ensure_loaded?(plugin) and function_exported?(plugin, :admin_panel, 0) do
      check(plugin.admin_panel())
    else
      :none
    end
  rescue
    error -> {:error, "admin_panel/0 raised: #{Exception.message(error)}"}
  catch
    kind, value -> {:error, "admin_panel/0 ended with #{kind}: #{inspect(value, limit: 5)}"}
  end

  # The SDK does not depend on LiveView, so it asks the module what every
  # LiveComponent answers: `__live__/0` with its kind, and `render/1`.
  defp check(module) when is_atom(module) and module not in [nil, true, false] do
    cond do
      not Code.ensure_loaded?(module) ->
        {:error, "admin_panel/0 names #{inspect(module)}, which cannot be loaded"}

      not component?(module) ->
        {:error, "admin_panel/0 names #{inspect(module)}, which is no LiveComponent"}

      true ->
        {:ok, module}
    end
  end

  defp check(other),
    do: {:error, "admin_panel/0 returns a LiveComponent module, not #{inspect(other)}"}

  # A `__live__/0` that fails is no LiveComponent's: the macro writes a
  # constant.
  defp component?(module) do
    function_exported?(module, :render, 1) and function_exported?(module, :__live__, 0) and
      match?(%{kind: :component}, module.__live__())
  rescue
    _error -> false
  catch
    _kind, _value -> false
  end
end
