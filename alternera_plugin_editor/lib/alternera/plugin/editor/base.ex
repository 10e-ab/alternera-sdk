defmodule Alternera.Plugin.Editor.Base do
  @moduledoc """
  The functions `use Alternera.Plugin.Editor` brings an editor
  (`put_settings/2`, `update_props/2`) and those its read-only guard calls.
  They are apart from `Alternera.Plugin.Editor` so that a bare
  `import Alternera.Plugin.Editor` never brings them into an editor that
  is not on the base and has functions of the same names.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3, assign_new: 3]

  @doc false
  def refused_read_only(module, event) do
    require Logger
    Logger.warning("#{inspect(module)}: refused #{inspect(event)}: the step is read only")
  end

  @doc false
  # Only the editor's own clauses not matching is an unknown event; a
  # FunctionClauseError from deeper down is the editor's bug, raised again.
  def unknown_event(module, %FunctionClauseError{} = error, stacktrace, event) do
    if error.module == module and error.arity == 3 and
         String.contains?(to_string(error.function), "handle_event") do
      require Logger
      Logger.warning("#{inspect(module)}: ignored the unknown event #{inspect(event)}")
    else
      reraise error, stacktrace
    end
  end

  @doc """
  What the base's `update/2` does: `assigns` on the socket, with
  `read_only` false and `errors`, `setting_errors` and `shared_names` `[]`
  until given, and the `prefix` kept when `assigns` bring none. An editor
  that overrides `update/2` calls it first.
  """
  @spec update_props(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def update_props(socket, assigns) do
    assigns = if assigns[:prefix] in [nil, ""], do: Map.delete(assigns, :prefix), else: assigns

    socket
    |> assign(assigns)
    |> assign_new(:read_only, fn -> false end)
    |> assign_new(:errors, fn -> [] end)
    |> assign_new(:setting_errors, fn -> [] end)
    |> assign_new(:shared_names, fn -> [] end)
    |> assign_new(:settings, fn -> %{} end)
  end

  @doc """
  Reports `settings` to the pipeline editor (`notify_step_settings_changed/2`)
  and assigns them, unless they are the ones the editor has: an edit that
  changes nothing sends nothing.
  """
  @spec put_settings(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def put_settings(socket, settings) when is_map(settings) do
    if settings == socket.assigns[:settings] do
      socket
    else
      Alternera.Plugin.Editor.notify_step_settings_changed(socket.assigns, settings)
      assign(socket, :settings, settings)
    end
  end
end
