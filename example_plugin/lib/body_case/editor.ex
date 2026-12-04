defmodule BodyCase.Editor do
  @moduledoc """
  Body case's step editor: a LiveComponent the pipeline editor renders with
  the props every step editor gets (`Alternera.Plugin.Editor`), which hands
  changed settings back with `notify_step_settings_changed/2`.
  """

  use Phoenix.LiveComponent

  import Alternera.Plugin.Editor, only: [notify_step_settings_changed: 2]

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} data-step-editor="body_case">
      <label for={@prefix <> "-case"} class="block text-sm font-medium">Case</label>
      <select
        id={@prefix <> "-case"}
        name={@prefix <> "[case]"}
        class="alternera-input-sm mt-1 w-48"
        disabled={assigns[:read_only] == true}
        phx-change="change"
        phx-target={@myself}
      >
        <option value="upper" selected={@settings["case"] != "lower"}>Upper case</option>
        <option value="lower" selected={@settings["case"] == "lower"}>Lower case</option>
      </select>
    </div>
    """
  end

  @impl true
  def handle_event("change", params, socket) do
    %{prefix: prefix, settings: settings} = socket.assigns
    mode = get_in(params, [prefix, "case"]) || "upper"
    notify_step_settings_changed(socket.assigns, Map.put(settings, "case", mode))
    {:noreply, socket}
  end
end
