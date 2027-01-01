defmodule Alternera.Plugin.InlineStepsTest do
  @moduledoc "The `inline:` trait option and `Alternera.Plugin.inline?/2`."
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Alternera.Plugin
  alias Alternera.Plugin.CallAdapter

  defmodule Silent do
    use Alternera.Plugin,
      sdk: 1,
      id: "inline_silent",
      name: "Silent",
      description: "Says nothing."

    def settings_schema, do: []
    def init(settings), do: {:ok, settings}
    def describe(_settings), do: "silent"
    def editor, do: __MODULE__
    def call(_inputs, _opts, _context), do: {:ok, []}
    # Without the option the function is not asked.
    def inline?(_opts), do: true
  end

  defmodule Always do
    use Alternera.Plugin,
      sdk: 1,
      id: "inline_always",
      name: "Always",
      description: "Promises for every step.",
      inline: true

    def settings_schema, do: []
    def init(settings), do: {:ok, settings}
    def describe(_settings), do: "always"
    def editor, do: __MODULE__
    def call(_inputs, _opts, _context), do: {:ok, []}
  end

  defmodule Sometimes do
    use Alternera.Plugin,
      sdk: 1,
      id: "inline_sometimes",
      name: "Sometimes",
      description: "Its settings decide.",
      inline: true

    def settings_schema, do: []
    def init(settings), do: {:ok, settings}
    def describe(_settings), do: "sometimes"
    def editor, do: __MODULE__
    def call(_inputs, _opts, _context), do: {:ok, []}
    def inline?(opts), do: opts[:safe]
  end

  defmodule Fails do
    use Alternera.Plugin,
      sdk: 1,
      id: "inline_fails",
      name: "Fails",
      description: "Cannot say.",
      inline: true

    def settings_schema, do: []
    def init(settings), do: {:ok, settings}
    def describe(_settings), do: "fails"
    def editor, do: __MODULE__
    def call(_inputs, _opts, _context), do: {:ok, []}
    def inline?(%{never: _}), do: true
  end

  test "a plugin that does not declare it promises nothing" do
    refute Plugin.inline?(Silent, %{})
    refute CallAdapter.flag(Silent, :inline?, %{}, nil)
  end

  test "a plugin that declares it promises for every step" do
    assert Plugin.inline?(Always, %{})
    assert CallAdapter.flag(Always, :inline?, %{}, nil)
  end

  test "inline?/1 decides per step, and only true is a promise" do
    assert Plugin.inline?(Sometimes, %{safe: true})
    refute Plugin.inline?(Sometimes, %{safe: false})
    refute Plugin.inline?(Sometimes, %{})
    refute Plugin.inline?(Sometimes, %{safe: :yes})
    refute CallAdapter.flag(Sometimes, :inline?, %{safe: false}, nil)
    assert CallAdapter.flag(Sometimes, :inline?, %{safe: true}, nil)
  end

  test "an inline?/1 that raises promises nothing, and its log line quotes no setting" do
    log =
      capture_log(fn -> refute Plugin.inline?(Fails, %{token: "hidden"}) end)

    assert log =~ "FunctionClauseError"
    refute log =~ "hidden"
  end

  test "a value read at several paths of one template is read as JSON once" do
    text = Jason.encode!(%{"a" => 1, "pad" => String.duplicate("x", 900_000)})
    data = %{pipeline_vars: %{"v" => text}}
    one = time(fn -> Plugin.Variables.resolve("${var.v.a}", data) end)
    template = String.duplicate("${var.v.a}", 200)
    assert Plugin.Variables.resolve(template, data) == String.duplicate("1", 200)
    assert time(fn -> Plugin.Variables.resolve(template, data) end) < 50 * max(one, 1_000)
    assert Process.get() |> Enum.all?(fn {key, _} -> not match?({Plugin.JsonPath, _}, key) end)
  end

  defp time(fun), do: fun |> :timer.tc() |> elem(0)
end
