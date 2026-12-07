defmodule Alternera.Plugin.UseOptionsTest do
  @moduledoc "`use Alternera.Plugin` stops the build on an option it cannot run with."
  use ExUnit.Case, async: true

  defp compile(refuses) do
    Code.compile_string("""
    defmodule Alternera.Plugin.UseOptionsTest.P#{System.unique_integer([:positive])} do
      use Alternera.Plugin, id: "p", name: "P", description: "P.", refuses: #{refuses}
      def init(s), do: {:ok, s}
      def call(_i, _o, _c), do: {:ok, []}
      def editor, do: nil
      def describe(_s), do: "p"
    end
    """)
  end

  test "refuses: as a map of type to status compiles" do
    assert [{_module, _binary}] = compile(~s(%{"throttled" => 429}))
  end

  for {bad, label} <- [
        {~s([throttled: 429]), "a keyword list"},
        {~s(%{throttled: 429}), "an atom type"},
        {~s(%{"throttled" => "429"}), "a status that is not an integer"},
        {~s(%{"throttled" => 99}), "a status outside 100..599"}
      ] do
    test "refuses: with #{label} stops the build" do
      error = assert_raise CompileError, fn -> compile(unquote(bad)) end
      assert Exception.message(error) =~ "refuses:"
    end
  end
end
