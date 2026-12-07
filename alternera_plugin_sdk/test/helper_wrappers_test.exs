defmodule Alternera.Plugin.HelperWrappersTest do
  @moduledoc """
  The helpers that call a plugin's optional callbacks for the host contain
  a throw or exit as they contain a raise; and the secret name rule is the
  proxy's (`[A-Z0-9_]+`) wherever the SDK reads a reference.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Alternera.Plugin
  alias Alternera.Plugin.Secret

  defmodule Faulty do
    use Alternera.Plugin, id: "test_faulty", name: "Faulty", description: "Faults."

    @impl Alternera.Plugin
    def init(settings), do: {:ok, settings}
    @impl Alternera.Plugin
    def call(_inputs, _opts, _context), do: {:ok, []}
    @impl Alternera.Plugin
    def editor, do: nil
    @impl Alternera.Plugin
    def describe(_settings), do: "faults"
    @impl Alternera.Plugin
    def save_warnings(%{"how" => "throw"}, _context), do: throw(:boom)
    def save_warnings(_settings, _context), do: exit(:boom)
    @impl Alternera.Plugin
    def variable_readers("throw"), do: throw(:boom)
    def variable_readers(_tenant), do: exit(:boom)
    @impl Alternera.Plugin
    def variables_changed("throw"), do: throw(:boom)
    def variables_changed(_tenant), do: exit(:boom)
  end

  test "a throw or exit in save_warnings/2 gives none, logged" do
    log =
      capture_log(fn ->
        assert Plugin.save_warnings(Faulty, %{"how" => "throw"}, %{tenant_id: "t"}) == []
        assert Plugin.save_warnings(Faulty, %{}, %{tenant_id: "t"}) == []
      end)

    assert log =~ "save_warnings/2"
  end

  test "a throw or exit in variable_readers/1 gives none, logged" do
    log =
      capture_log(fn ->
        assert Plugin.variable_readers(Faulty, "throw") == []
        assert Plugin.variable_readers(Faulty, "exit") == []
      end)

    assert log =~ "variable_readers/1"
  end

  test "a throw or exit in variables_changed/1 is logged" do
    log =
      capture_log(fn ->
        assert Plugin.variables_changed(Faulty, "throw") == :ok
        assert Plugin.variables_changed(Faulty, "exit") == :ok
      end)

    assert log =~ "variables_changed/1"
  end

  defmodule ThrowingFilter do
    def abort(_reason, _state), do: throw(:boom)
  end

  test "a throw in a body filter's abort/2 is logged" do
    log =
      capture_log(fn ->
        assert Alternera.Plugin.CallAdapter.stream_abort("failed", {ThrowingFilter, nil}) == :ok
      end)

    assert log =~ "abort/2"
  end

  describe "secret names" do
    test "reveal/3 takes the names the proxy defines, stamped or not" do
      context = %{reveal_keys: ["k"], test_secrets: %{"API_KEY" => "v", "api_key" => "w"}}
      assert {:ok, %Secret{name: "API_KEY"}} = Secret.reveal(context, "k", "{{secret.API_KEY}}")

      assert {:ok, %Secret{name: "API_KEY"}} =
               Secret.reveal(context, "k", "{{secret.API_KEY.#{String.duplicate("a", 22)}}}")

      # Not a name the proxy defines, so not a reference.
      assert {:error, _} = Secret.reveal(context, "k", "{{secret.api_key}}")
      refute Secret.reference?("{{secret.api_key}}")
    end
  end
end
