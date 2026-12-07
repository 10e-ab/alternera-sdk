defmodule Alternera.Plugin.HostImplTest do
  @moduledoc """
  `Host.impl/0`: the configured host; without one, the test host only
  under `mix test`, and anywhere else a clear error rather than in-memory
  stores.
  """
  use ExUnit.Case, async: false

  alias Alternera.Plugin.Host

  test "the SDK configures no host of its own" do
    assert Application.get_env(:alternera_plugin_sdk, :host) == nil
  end

  test "under mix test, with no host configured, the test host answers" do
    assert Host.impl() == Alternera.Plugin.Test.Host
  end

  test "a configured host wins" do
    assert Host.resolve({:ok, MyApp.Host}, true) == MyApp.Host
    assert Host.resolve({:ok, MyApp.Host}, false) == MyApp.Host
  end

  test "outside mix test, no host configured is an error naming the fix" do
    error = assert_raise RuntimeError, fn -> Host.resolve(:error, false) end
    assert Exception.message(error) =~ "config :alternera_plugin_sdk, :host"
  end
end
