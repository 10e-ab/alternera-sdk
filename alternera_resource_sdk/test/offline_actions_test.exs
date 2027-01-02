defmodule Alternera.Resource.OfflineActionsTest do
  @moduledoc """
  `Alternera.Resource.read/2` with and without a database, and what a package's
  tests say of an action in `offline_actions`.
  """

  use ExUnit.Case, async: true

  require Ash.Query

  alias Alternera.Resource
  alias Alternera.Resource.Info
  alias Alternera.Resource.InMemory
  alias Alternera.Resource.Sample.Guarded
  alias Alternera.Resource.Sample.Part
  alias Alternera.Resource.Sample.Thing
  alias Alternera.Resource.Test
  alias Alternera.Resource.Test.Host

  setup context do
    Test.checkout(context)
    tenant = Test.create_tenant!()
    opts = [tenant: tenant, actor: %{system: true}]

    things =
      for {code, name, weight} <- [
            {"AA", "Bolt", "1.5"},
            {"BB", "Nut", "1.50"},
            {"CC", "Cog", nil}
          ] do
        Ash.create!(Thing, %{code: code, name: name, weight: weight}, opts)
      end

    [a, b, _c] = things

    for {name, count, thing} <- [{"x", 2, a}, {"y", 3, a}, {"z", 4, b}],
        do: Ash.create!(Part, %{name: name, count: count, thing_id: thing.id}, opts)

    # Another tenant's, with the same code.
    other = Test.create_tenant!()
    Ash.create!(Thing, %{code: "AA", name: "Theirs"}, tenant: other, actor: %{system: true})
    %{opts: opts, tenant: tenant, a: a, b: b}
  end

  # The same query, from the database and without it.
  defp both(query, opts) do
    there = Resource.read(query, opts)
    away = Host.without_database(fn -> Resource.read(query, opts) end)
    {plain(there), plain(away)}
  end

  defp plain({:ok, records}), do: Enum.map(records, &InMemory.keep/1)
  defp plain(other), do: other

  test "filter, sort, limit and offset answer the same", %{opts: opts, a: a, b: b} do
    for query <- [
          Ash.Query.sort(Thing, code: :desc),
          Part |> Ash.Query.sort(count: :desc) |> Ash.Query.limit(1) |> Ash.Query.offset(1),
          Ash.Query.filter(Thing, code == "AA"),
          Ash.Query.filter(Thing, string_downcase(code) == "bb"),
          Thing |> Ash.Query.filter(weight == ^Decimal.new("1.5")) |> Ash.Query.sort(:code),
          Ash.Query.filter(Thing, is_nil(weight)),
          Part
          |> Ash.Query.filter(thing_id in ^[a.id, b.id] and count > 2)
          |> Ash.Query.sort(count: :desc),
          Part |> Ash.Query.filter(thing_id == ^a.id or count == 4) |> Ash.Query.sort(:name),
          Ash.Query.filter(Thing, code == "ZZ")
        ] do
      {there, away} = both(query, opts)
      assert is_list(there)
      assert away == there, inspect(query)
    end
  end

  test "a belongs_to is loaded, with a query of its own", %{opts: opts} do
    query = Part |> Ash.Query.sort(:name) |> Ash.Query.load(:thing)

    Host.without_database(fn ->
      assert {:ok, parts} = Resource.read(query, opts)
      assert Enum.map(parts, & &1.thing.code) == ["AA", "AA", "BB"]

      only_b = Ash.Query.load(Part, thing: Ash.Query.filter(Thing, code == "BB"))
      assert {:ok, parts} = Resource.read(Ash.Query.sort(only_b, :name), opts)
      assert Enum.map(parts, &(&1.thing && &1.thing.code)) == [nil, nil, "BB"]
    end)
  end

  test "read_one answers one, none, or an error for more", %{opts: opts} do
    for there? <- [true, false] do
      Host.put_database(there?)

      assert {:ok, %{name: "Bolt"}} =
               Resource.read_one(Ash.Query.filter(Thing, code == "AA"), opts)

      assert {:ok, nil} = Resource.read_one(Ash.Query.filter(Thing, code == "ZZ"), opts)
      assert {:error, error} = Resource.read_one(Thing, opts)
      assert Exception.message(error) =~ "at most one"
    end
  end

  test "the policies decide without the database too", %{tenant: tenant} do
    Host.put_database(false)

    assert {:ok, [_, _, _]} =
             Resource.read(Thing, tenant: tenant, actor: Host.actor([tenant], :viewer))

    for actor <- [nil, Host.actor([Test.create_tenant!()])] do
      # Nothing, as the database answers such an actor.
      assert {:ok, []} = Ash.read(Thing, tenant: tenant, actor: actor)
      assert {:ok, []} = Resource.read(Thing, tenant: tenant, actor: actor)
    end

    assert {:error, _no_tenant} = Resource.read(Thing, actor: %{system: true})
  end

  test "what the records cannot answer is refused", %{opts: opts} do
    Host.put_database(false)

    for {query, why} <- [
          {Ash.Query.filter(Part, thing.code == "AA"), "more than its own attributes"},
          {Ash.Query.filter(Part, exists(thing, code == "AA")), "more than its own attributes"},
          {Ash.Query.load(Part, :thing_code), "loads a calculation"},
          {Ash.Query.sort(Part, :thing_code), "sorts by a calculation"},
          {Part |> Ash.Query.sort(:name) |> Ash.Query.limit(1), "sorts by a text"},
          {Ash.Query.filter(Part, name > "a"), "the order of texts"},
          {Ash.Query.after_action(Part, fn _query, parts -> {:ok, parts} end), "before or after"}
        ] do
      assert {:error, error} = Resource.read(query, opts)
      assert Exception.message(error) =~ why
    end

    for {option, why} <- [{[page: [limit: 1]], "a page"}, {[lock: :for_update], "option lock"}] do
      assert {:error, error} = Resource.read(Part, opts ++ option)
      assert Exception.message(error) =~ why
    end
  end

  test "the options, a scope and the query itself say who reads, and what is loaded", %{
    opts: opts,
    tenant: tenant
  } do
    scope = %{actor: opts[:actor], tenant: tenant}
    made = Ash.Query.for_read(Thing, :read, %{}, opts)

    for there? <- [true, false] do
      Host.put_database(there?)
      assert {:ok, [_, _, _]} = Resource.read(Thing, scope: scope)
      assert {:ok, [_, _, _]} = Resource.read(made)
      assert {:ok, parts} = Resource.read(Part, opts ++ [load: [:thing]])
      assert Enum.all?(parts, &is_binary(&1.thing.code))
    end
  end

  test "what a policy decides on the records is refused, and not passed by", %{tenant: tenant} do
    fetch = fn _resource, _tenant, _wanted -> {:ok, [struct(Guarded, id: "1", margin: 5)]} end
    opts = [tenant: tenant, actor: %{id: "u"}]

    for {action, why} <- [read: "field policies", checked: "record by record"] do
      query = Ash.Query.for_read(Guarded, action, %{}, opts)
      assert {:error, error} = InMemory.read(query, opts, fetch)
      assert Exception.message(error) =~ why
    end

    assert {:ok, [%{margin: 5}]} = InMemory.read(Guarded, [authorize?: false] ++ opts, fetch)
  end

  test "an offline action runs without the database", %{opts: opts} do
    run = fn action ->
      Thing |> Ash.ActionInput.for_action(action, %{code: "AA"}, opts) |> Ash.run_action()
    end

    assert run.(:parts) == {:ok, 5}
    assert Host.without_database(fn -> run.(:parts) end) == {:ok, 5}

    assert_raise RuntimeError, ~r/the database was asked while it is away/, fn ->
      Host.without_database(fn -> run.(:parts_past_read) end)
    end

    assert Info.offline_actions(Thing) == [parts: [Part, Thing]]
  end

  test "keep and restore give the record back without what it had loaded", %{opts: opts} do
    [part | _] = Part |> Ash.Query.load(:thing) |> Ash.read!(opts)
    restored = InMemory.restore(Part, InMemory.keep(part))

    assert InMemory.keep(restored) == InMemory.keep(part)
    assert restored.__meta__.state == :loaded
    assert %Ash.NotLoaded{} = restored.thing
    # A field of a version of the package that is gone.
    assert %Part{name: "x"} = InMemory.restore(Part, %{name: "x", gone: 1})
  end
end
