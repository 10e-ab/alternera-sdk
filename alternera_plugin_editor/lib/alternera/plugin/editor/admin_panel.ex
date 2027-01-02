defmodule Alternera.Plugin.Editor.AdminPanel do
  @moduledoc """
  Provisional, as `Alternera.Plugin.Provisional.Admin` is: a change to it
  needs a changelog line but no new major.

  What a plugin's admin panel builds on: the props the host's page of
  plugins gives it, the way to the plugin's steps in the installation's
  pipelines (`held_steps/1`) and, from `Alternera.UIKit`, the proxy's look
  (`icon/1`, `callout/1`, `badge/1`, `copy_button/1`, `disclosure/1`).

  An admin panel is a LiveComponent the host mounts on its page of
  plugins, for the installation, under the plugin's name, one per plugin.
  It shows
  what the plugin holds for the whole installation and lets whoever
  administers it act on that. A plugin writes one like this, and its
  `admin_panel/0` (`Alternera.Plugin.Provisional.Admin`) returns the
  module:

      defmodule MyPlugin.AdminPanel do
        use Alternera.Plugin.Editor.AdminPanel

        @impl true
        def render(assigns) do
          ~H\"\"\"
          <div id={@id}>
            <button
              :if={not @read_only}
              type="button"
              id={@id <> "-clear"}
              class="alternera-btn alternera-btn-secondary alternera-btn-xs"
              phx-click="clear"
              phx-target={@myself}
            >
              Clear the cache
            </button>
          </div>
          \"\"\"
        end

        @impl true
        def handle_event("clear", _params, socket) do
          MyPlugin.Cache.clear()
          {:noreply, socket}
        end
      end

  ## Props

  Every admin panel gets all of these on every update (`props/0` lists
  them). A panel reads what it needs and ignores the rest.

    * `id`: the LiveComponent's id. Put it on the root element, and start
      every DOM id in the panel with it, so that two panels never collide.
    * `plugin`: the plugin id, a string.
    * `plugin_module`: the plugin's module.
    * `read_only`: a boolean. When true the user may look and not act: the
      panel draws no control that changes something, refuses its events
      and logs them. The host decides it (who may manage the installation's
      plugins), and a panel asks nothing else about the user.
    * `current_user_id`: the signed-in user's id, nil where none is known:
      who did something, for a panel that records it. Never a permission.
    * `steps`: the way to the plugin's steps
      (`t:Alternera.Plugin.Provisional.Admin.steps/0`), for `held_steps/1`.
      A panel passes its assigns to that function and does not call this
      itself.

  The host may mount a panel again at any time: after the page reconnects,
  and after the panel failed. A panel is then new, with nothing of what it
  held, so it reads what it shows from the plugin, not from its assigns.

  ## Events and state

  A panel's events go to itself (`phx-target={@myself}`). What it holds
  between them (a question it asked, the outcome of an action) is its own
  assigns; the host keeps nothing for it and is told nothing.

  A panel is a component, so it gets no process messages: what its code
  sends to `self()`, a PubSub topic it subscribes to and a task's reply
  arrive at the host's view, which drops them. A panel that has to hear of
  something later is updated with `Phoenix.LiveView.send_update/3`, from
  the process that knows.

  A panel that defines no `handle_event/3` has no guard, and no events:
  the host's view fails on one a client sends it, as any component does.

  The host keeps a panel apart from its page: a panel that raises is
  mounted again, new, and the page and the plugin's switch go on working;
  a host may stop trying a panel that fails each time it is drawn. That is
  the host's net, not a way to report a failure: a panel handles what can
  fail (a file, a call to another node) and says so in its own markup.

  ## JS hooks and CSS

  As for a step editor (`Alternera.Plugin.Editor`, "JS hooks and CSS"):
  a colocated hook for JavaScript, and the proxy's classes by name
  (`alternera-btn`, `alternera-table`, `alternera-pill`), which the
  proxy's build generates for a package.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3, assign_new: 3]

  alias Alternera.Plugin.Provisional.Admin

  @props ~w(id plugin plugin_module read_only current_user_id steps)a

  @doc """
  Makes a LiveComponent an admin panel, with what every panel writes by
  hand:

    * `use Phoenix.LiveComponent`, `import Alternera.UIKit`, `held_steps/1`
      and `require Logger`;
    * `update/2` (overridable): the props assigned, with `read_only` true
      until the host says otherwise (`update_props/2`);
    * a read-only guard around the panel's `handle_event/3`: while
      `read_only`, every event is logged and refused; an event no clause
      takes is logged and ignored, not a crash.

  The base's `update/2` and its wrapper around `handle_event/3` carry
  `@impl true`, so the panel marks its own callbacks (`render/1`,
  `handle_event/3`, a `mount/1`) with `@impl true` too, or the compiler
  warns about the ones it does not.
  """
  defmacro __using__(_opts) do
    quote do
      use Phoenix.LiveComponent
      import Alternera.UIKit
      import Alternera.Plugin.Editor.AdminPanel, only: [held_steps: 1, update_props: 2]
      require Logger

      @before_compile Alternera.Plugin.Editor.AdminPanel

      @impl true
      def update(assigns, socket),
        do: {:ok, Alternera.Plugin.Editor.AdminPanel.update_props(socket, assigns)}

      defoverridable update: 2
    end
  end

  @doc false
  defmacro __before_compile__(env) do
    if Module.defines?(env.module, {:handle_event, 3}, :def) do
      quote do
        defoverridable handle_event: 3

        @impl true
        def handle_event(event, params, socket) do
          # Anything but an explicit false is read only: a panel the host
          # told nothing changes nothing.
          if socket.assigns[:read_only] == false do
            try do
              super(event, params, socket)
            rescue
              error in FunctionClauseError ->
                Alternera.Plugin.Editor.Base.unknown_event(
                  __MODULE__,
                  error,
                  __STACKTRACE__,
                  event
                )

                {:noreply, socket}
            end
          else
            Alternera.Plugin.Editor.AdminPanel.refused_read_only(__MODULE__, event)
            {:noreply, socket}
          end
        end
      end
    end
  end

  @doc "The assigns every admin panel gets, in the order the host passes them."
  @spec props() :: [atom()]
  def props, do: @props

  @doc """
  What the base's `update/2` does: `assigns` on the socket, with
  `read_only` true and `current_user_id` nil until given. A panel that
  overrides `update/2` calls it first.
  """
  @spec update_props(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def update_props(socket, assigns) do
    socket = socket |> assign(assigns) |> assign_new(:current_user_id, fn -> nil end)

    # Anything but false is read only, as the guard reads it; a boolean, so
    # that a template's `not @read_only` holds for a host that gave nil.
    assign(socket, :read_only, Map.get(socket.assigns, :read_only, true) != false)
  end

  @doc """
  The plugin's steps as the installation's pipelines hold them
  (`t:Alternera.Plugin.Provisional.Admin.holding/0`), every tenant's,
  sorted as the host lists pipelines. `assigns` are the panel's own: `steps`
  is the host's way to them and `plugin` the plugin they are of.

  The host reads every pipeline for it, so a panel asks when it is first
  shown and after it changed something, and keeps the answer in its
  assigns; it does not ask on every render. `{:error, reason}` when the
  host could not read them, which the host has logged, or gave the panel no
  way to them (`:unavailable`), or when the host's read raised (`:raised`)
  or answered something else (`:unexpected`), which this logs: the panel
  then says that it does not know, and does not take it for "no pipeline".
  It never raises.
  """
  @spec held_steps(map()) :: {:ok, [Admin.holding()]} | {:error, term()}
  def held_steps(%{steps: steps, plugin: plugin})
      when is_function(steps, 1) and is_binary(plugin) do
    case steps.(plugin) do
      {:ok, held} when is_list(held) ->
        {:ok, held}

      {:error, reason} ->
        {:error, reason}

      other ->
        require Logger

        Logger.error(
          "held_steps for #{plugin}: the host answered #{inspect(other, limit: 5)}, not {:ok, list} or {:error, reason}"
        )

        {:error, :unexpected}
    end
  rescue
    error ->
      require Logger

      Logger.error(
        "held_steps for #{plugin}: the host's read raised: " <>
          Exception.format(:error, error, __STACKTRACE__)
      )

      {:error, :raised}
  end

  def held_steps(_assigns), do: {:error, :unavailable}

  @doc false
  def refused_read_only(module, event) do
    require Logger
    Logger.warning("#{inspect(module)}: refused #{inspect(event)}: the panel is read only")
  end
end
