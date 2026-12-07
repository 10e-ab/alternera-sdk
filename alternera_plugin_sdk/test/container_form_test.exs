defmodule Alternera.Plugin.ContainerFormTest do
  @moduledoc """
  `Plugin.CallAdapter.enter_all/2` and `leave_all/3`, the container form
  around an outbound call: a plugin that raises in either does not leak
  what the others hold, and `leave/3` gets the `context.inputs` the
  contract promises.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Alternera.Plugin.CallAdapter
  alias Alternera.Plugin.Inputs

  defmodule Holder do
    use Alternera.Plugin, id: "test_holder", name: "Holder", description: "Holds."

    @impl Alternera.Plugin
    def init(settings), do: {:ok, settings}
    @impl Alternera.Plugin
    def call(_inputs, opts, _context), do: {:hold, opts.name}
    @impl Alternera.Plugin
    def leave(name, outcome, context) do
      send(self(), {:left, name, outcome, Map.get(context, :inputs)})
      if name == :raise_on_leave, do: raise("leave failed")
      :ok
    end

    @impl Alternera.Plugin
    def editor, do: nil
    @impl Alternera.Plugin
    def describe(_settings), do: "holds"
  end

  defmodule Raiser do
    use Alternera.Plugin, id: "test_raiser", name: "Raiser", description: "Raises."

    @impl Alternera.Plugin
    def init(settings), do: {:ok, settings}
    @impl Alternera.Plugin
    def call(_inputs, %{kind: :throw}, _context), do: throw(:boom)
    def call(_inputs, %{kind: :exit}, _context), do: exit(:boom)
    def call(_inputs, _opts, _context), do: raise("call failed")
    @impl Alternera.Plugin
    def leave(_state, _outcome, _context), do: :ok
    @impl Alternera.Plugin
    def editor, do: nil
    @impl Alternera.Plugin
    def describe(_settings), do: "raises"
  end

  test "a call/3 that raises leaves what was entered before it and fails the call" do
    log =
      capture_log(fn ->
        assert {:error, "crashed", _message, %{status: 500}} =
                 CallAdapter.enter_all(
                   [{Holder, %{name: :first}}, {Raiser, %{kind: :raise}}],
                   %{}
                 )
      end)

    assert_received {:left, :first, :not_sent, _inputs}
    assert log =~ "call failed"
  end

  test "a throw or exit in call/3 is contained the same way" do
    for kind <- [:throw, :exit] do
      capture_log(fn ->
        assert {:error, "crashed", _message, %{status: 500}} =
                 CallAdapter.enter_all([{Holder, %{name: kind}}, {Raiser, %{kind: kind}}], %{})
      end)

      assert_received {:left, ^kind, :not_sent, _inputs}
    end
  end

  test "a leave/3 that raises does not skip the remaining leaves" do
    {:ok, entered} =
      CallAdapter.enter_all([{Holder, %{name: :outer}}, {Holder, %{name: :raise_on_leave}}], %{})

    log = capture_log(fn -> assert :ok = CallAdapter.leave_all(entered, :ok, %{}) end)

    assert_received {:left, :raise_on_leave, :ok, _inputs}
    assert_received {:left, :outer, :ok, _inputs}
    assert log =~ "leave failed"
  end

  test "leave/3 gets context.inputs, an empty exchange" do
    {:ok, entered} = CallAdapter.enter_all([{Holder, %{name: :one}}], %{})
    :ok = CallAdapter.leave_all(entered, :ok, %{})
    assert_received {:left, :one, :ok, %Inputs{}}
  end
end
