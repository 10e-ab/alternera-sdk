defmodule BodyCase.Editor do
  @moduledoc """
  Body case's step editor: a LiveComponent the pipeline editor renders with
  the props every step editor gets (`Alternera.Plugin.Editor`), which hands
  changed settings back with `put_settings/2`.

  `use Alternera.Plugin.Editor` brings `update/2`, the read-only guard and
  `put_settings/2`. A plugin with only fields like this one's could leave
  `editor/0` out and get `Alternera.Plugin.Editor.Default`, drawn from its
  schema; this one draws its own to show how.
  """

  use Alternera.Plugin.Editor

  alias Alternera.Plugin.Editor.RowErrors

  @impl true
  def render(assigns) do
    # A `settings: :cast` plugin's errors come keyed in `setting_errors`.
    error = RowErrors.at(assigns.setting_errors, ["case"])
    assigns = assign(assigns, :case_error, error && RowErrors.field_text(error))

    ~H"""
    <div id={@id} data-step-editor="body_case">
      <label for={@prefix <> "-case"} class="block text-sm font-medium">Case</label>
      <select
        id={@prefix <> "-case"}
        name={@prefix <> "[case]"}
        class="alternera-input-sm mt-1 w-48"
        disabled={@read_only}
        phx-change="change"
        phx-target={@myself}
      >
        <option value="upper" selected={@settings["case"] != "lower"}>Upper case</option>
        <option value="lower" selected={@settings["case"] == "lower"}>Lower case</option>
      </select>
      <p :if={@case_error} class="mt-1 text-xs text-red-700">{@case_error}</p>
    </div>
    """
  end

  @impl true
  def handle_event("change", params, socket) do
    %{prefix: prefix, settings: settings} = socket.assigns
    mode = get_in(params, [prefix, "case"]) || "upper"
    {:noreply, put_settings(socket, Map.put(settings, "case", mode))}
  end
end
