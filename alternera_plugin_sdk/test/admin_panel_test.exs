defmodule Alternera.Plugin.AdminPanelTest do
  @moduledoc "`Alternera.Plugin.Provisional.Admin`: a plugin's `admin_panel/0`, read and checked."
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Alternera.Plugin.Provisional.Admin
  alias Alternera.Plugin.Test, as: PluginTest

  # What a LiveComponent answers, without LiveView: the SDK has none.
  defmodule Panel do
    def __live__, do: %{kind: :component}
    def render(_assigns), do: nil
  end

  defmodule View do
    def __live__, do: %{kind: :view}
    def render(_assigns), do: nil
  end

  defmodule Without do
    def editor, do: nil
  end

  defmodule With do
    @behaviour Admin
    @impl true
    def admin_panel, do: Panel
  end

  defmodule NamesAView do
    def admin_panel, do: View
  end

  defmodule NamesNothing do
    def admin_panel, do: nil
  end

  defmodule NamesAMissingModule do
    def admin_panel, do: Alternera.Plugin.AdminPanelTest.Gone
  end

  defmodule Raises do
    def admin_panel, do: raise("no panel today")
  end

  defmodule Throws do
    def admin_panel, do: throw(:no_panel)
  end

  defmodule Exits do
    def admin_panel, do: exit(:no_panel)
  end

  defmodule BrokenLive do
    def __live__, do: raise("live broke")
    def render(_assigns), do: nil
  end

  defmodule NamesABrokenComponent do
    def admin_panel, do: BrokenLive
  end

  test "a plugin without the callback has no panel and no problem" do
    assert Admin.panel(Without) == nil
    assert Admin.problems(Without) == []
  end

  test "a plugin's panel is the LiveComponent it names" do
    assert Admin.panel(With) == Panel
    assert Admin.problems(With) == []
    assert PluginTest.admin_panel_problems(With) == []
  end

  test "a panel that is no LiveComponent, or a callback that fails, is a problem, logged, and not shown" do
    for {plugin, words} <- [
          {NamesAView, "is no LiveComponent"},
          {NamesNothing, "not nil"},
          {NamesAMissingModule, "cannot be loaded"},
          {Raises, "no panel today"},
          {Throws, "ended with throw: :no_panel"},
          {Exits, "ended with exit: :no_panel"},
          {NamesABrokenComponent, "is no LiveComponent"}
        ] do
      assert [problem] = Admin.problems(plugin)
      assert problem =~ words

      log = capture_log(fn -> assert Admin.panel(plugin) == nil end)
      assert log =~ "no admin panel is shown"
      assert log =~ words
    end
  end
end
