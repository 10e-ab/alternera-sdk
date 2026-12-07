defmodule Alternera.Plugin.Provisional.StoreContextTest do
  @moduledoc """
  `Provisional.Store` and `Provisional.Files` take the step's context in
  place of a tenant: the store tenant, the dry run and the plugin id come
  from it, as `Rate` and `Outbound` take theirs.
  """
  use ExUnit.Case, async: true

  alias Alternera.Plugin.Provisional.Files
  alias Alternera.Plugin.Provisional.Store

  defp tenant, do: "t#{System.unique_integer([:positive])}"

  test "a context's store_tenant wins over its tenant_id" do
    {t, env} = {tenant(), tenant()}
    context = %{tenant_id: t, store_tenant: env}

    assert :ok = Store.put(context, "s", "k", 1)
    assert {:ok, %{value: 1}} = Store.get(env, "s", "k")
    assert :miss = Store.get(t, "s", "k")
    assert {:ok, %{value: 1}} = Store.get(context, "s", "k")
    assert {:ok, 2, _} = Store.update(context, "s", "k", {:increment, 1})
    assert {:ok, [%{key: "k", value: 2}], _} = Store.entries(context, "s")
    assert {:ok, true} = Store.delete(context, "s", "k")
    refute Store.secret?(context, "s")
  end

  test "without store_tenant, the tenant_id" do
    t = tenant()
    assert :ok = Store.put(%{tenant_id: t}, "s", "k", "v")
    assert {:ok, %{value: "v"}} = Store.get(t, "s", "k")
  end

  test "a dry run writes nothing, unless the store is the test run's own" do
    t = tenant()
    assert :ok = Store.put(%{tenant_id: t, dry_run?: true}, "s", "k", 1)
    assert :miss = Store.get(t, "s", "k")

    assert :ok = Store.put(%{tenant_id: t, dry_run?: true, store_private?: true}, "s", "k", 1)
    assert {:ok, %{value: 1}} = Store.get(t, "s", "k")

    # An explicit option wins over the context.
    assert {:ok, true} = Store.delete(%{tenant_id: t}, "s", "k", dry_run?: true)
    assert {:ok, %{value: 1}} = Store.get(t, "s", "k")
  end

  test "Files take a context for the tenant" do
    t = tenant()
    context = %{tenant_id: t}
    assert {:ok, %{digest: digest}} = Files.put(context, "wasm", "bytes", %{})
    assert {:ok, "bytes"} = Files.bytes(context, "wasm", digest)
    assert {:ok, %{digest: ^digest}} = Files.info(context, "wasm", digest)
    assert {:ok, [_]} = Files.list(context, "wasm")
    assert {:ok, used} = Files.used_bytes(context, "wasm")
    assert used > 0
  end
end
