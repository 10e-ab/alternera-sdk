defmodule Alternera.Plugin.Editor.AdminPanelTest do
  @moduledoc "`use Alternera.Plugin.Editor.AdminPanel`: the props, the read-only guard, `held_steps/1`."
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Alternera.Plugin.Editor.AdminPanel
  alias Alternera.Plugin.Provisional.Admin

  defmodule Panel do
    use Alternera.Plugin.Editor.AdminPanel

    @impl true
    def render(assigns) do
      ~H"""
      <div id={@id} data-plugin={@plugin}>
        <.badge :if={@read_only} color="gray">Read only</.badge>
        <button
          :if={not @read_only}
          type="button"
          id={@id <> "-clear"}
          phx-click="clear"
          phx-target={@myself}
        >
          Clear
        </button>
      </div>
      """
    end

    @impl true
    def handle_event("clear", _params, socket), do: {:noreply, assign(socket, :cleared, true)}
  end

  defmodule Plugin do
    @behaviour Admin
    @impl true
    def admin_panel, do: Panel
  end

  defp socket(assigns),
    do: %Phoenix.LiveView.Socket{assigns: Map.merge(%{__changed__: %{}}, assigns)}

  test "a panel on the base is what admin_panel/0 promises" do
    assert Admin.panel(Plugin) == Panel
    assert Admin.problems(Plugin) == []
  end

  test "the props are assigned, read only until the host says otherwise" do
    assert :read_only in AdminPanel.props()

    html = render_component(Panel, id: "plugin-x-panel", plugin: "x")
    assert html =~ ~s(id="plugin-x-panel")
    assert html =~ "Read only"
    refute html =~ "Clear"

    html = render_component(Panel, id: "plugin-x-panel", plugin: "x", read_only: false)
    assert html =~ ~s(id="plugin-x-panel-clear")
  end

  test "an event is refused while the panel is read only, and logged" do
    for assigns <- [%{read_only: true}, %{}] do
      log =
        capture_log(fn ->
          assert {:noreply, socket} = Panel.handle_event("clear", %{}, socket(assigns))
          refute socket.assigns[:cleared]
        end)

      assert log =~ "refused \"clear\": the panel is read only"
    end
  end

  test "an event runs when the host said the user may act; an unknown one is ignored" do
    assert {:noreply, socket} = Panel.handle_event("clear", %{}, socket(%{read_only: false}))
    assert socket.assigns.cleared

    log =
      capture_log(fn ->
        assert {:noreply, _socket} = Panel.handle_event("other", %{}, socket(%{read_only: false}))
      end)

    assert log =~ "ignored the unknown event \"other\""
  end

  test "held_steps asks the host's way for the plugin's steps" do
    held = [
      %{
        pipeline: %{
          id: "p1",
          name: "Orders",
          tenant_id: "t1",
          tenant_name: "Acme",
          tenant_slug: "acme"
        },
        steps: [%{id: "s1", settings: %{"uses" => %{}}, revision: :stored}]
      }
    ]

    steps = fn "x" -> {:ok, held} end
    assert AdminPanel.held_steps(%{steps: steps, plugin: "x"}) == {:ok, held}

    failing = fn "x" -> {:error, :down} end
    assert AdminPanel.held_steps(%{steps: failing, plugin: "x"}) == {:error, :down}
  end

  test "held_steps never raises: a host that raises or answers something else is an error, logged" do
    log =
      capture_log(fn ->
        assert AdminPanel.held_steps(%{steps: fn _id -> raise "db away" end, plugin: "x"}) ==
                 {:error, :raised}

        assert AdminPanel.held_steps(%{steps: fn _id -> {:ok, %{}} end, plugin: "x"}) ==
                 {:error, :unexpected}

        assert AdminPanel.held_steps(%{steps: fn _id -> :error end, plugin: "x"}) ==
                 {:error, :unexpected}
      end)

    assert log =~ "db away"
    assert log =~ "the host answered"
  end

  test "read_only is a boolean whatever the host gave" do
    html = render_component(Panel, id: "p", plugin: "x", read_only: nil)
    assert html =~ "Read only"
  end

  test "held_steps says so when the host gave no way" do
    assert AdminPanel.held_steps(%{plugin: "x"}) == {:error, :unavailable}
    assert AdminPanel.held_steps(%{steps: nil, plugin: "x"}) == {:error, :unavailable}
  end
end
