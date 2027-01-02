defmodule Alternera.Resource.Test.Host do
  @moduledoc """
  The host a package's own tests run against, with no proxy around.

  An actor is a map: `%{system: true}` for the system, or
  `%{id: uuid, roles: %{tenant_id => role}}`, where any role may read and
  `:tenant_admin` may write. Resources are available unless a test turns them
  off with `put_available(false)`; the setting is per process (and the processes it
  starts, through `$callers`), so async tests do not see each other's.
  `changed/3` sends `{:resource_changed, tenant_id, name, key}` to the
  calling process, so a test can `assert_received` it.

  `put_database(false)` has `Alternera.Resource.read/2` answer as a host does whose
  database is away: from records in memory, of the resources that an action of
  the package lists in `offline_actions`. The test's database is still there, so a
  read that goes past `read/2` is not noticed here: `without_database/1` has Ash's own
  reads of the package fail too.
  """

  @behaviour Alternera.Resource.Host

  alias Alternera.Resource.Info
  alias Alternera.Resource.InMemory
  alias Alternera.Resource.Repo

  @available_key {__MODULE__, :available}
  @database_key {__MODULE__, :database}
  @fetching_key {__MODULE__, :fetching}

  @doc "Makes resources available or not for the calling process and its callees."
  @spec put_available(boolean()) :: :ok
  def put_available(available) when is_boolean(available) do
    Process.put(@available_key, available)
    :ok
  end

  @doc "Makes the database away, or not, for the calling process and its callees."
  @spec put_database(boolean()) :: :ok
  def put_database(there?) when is_boolean(there?) do
    Process.put(@database_key, there?)
    :ok
  end

  @doc """
  Runs `fun` as with `put_database(false)`, and raises when it asked the database for
  anything: what an action listed in `offline_actions` must not do.
  """
  @spec without_database((-> result)) :: result when result: term()
  def without_database(fun) do
    handler = {__MODULE__, make_ref()}
    event = (Repo.config()[:telemetry_prefix] || [:alternera, :resource, :repo]) ++ [:query]
    :ok = :telemetry.attach(handler, event, &__MODULE__.asked/4, self())
    put_database(false)

    try do
      result = fun.()

      receive do
        {^event, sql} -> raise "the database was asked while it is away: #{sql}"
      after
        0 -> result
      end
    after
      put_database(true)
      :telemetry.detach(handler)
    end
  end

  @doc false
  # Runs in the process that asked.
  def asked(event, _measurements, %{query: sql}, test) do
    callers = [self() | Process.get(:"$callers", [])]
    if test in callers and not Process.get(@fetching_key, false), do: send(test, {event, sql})
  end

  @doc "A stand-in user with `role` in each of `tenant_ids`."
  @spec actor([String.t()], atom()) :: map()
  def actor(tenant_ids, role \\ :tenant_admin) do
    %{id: Ecto.UUID.generate(), roles: Map.new(List.wrap(tenant_ids), &{&1, role})}
  end

  @impl true
  def system_actor?(%{system: true}), do: true
  def system_actor?(_actor), do: false

  @impl true
  def available?, do: said(@available_key)

  @impl true
  def read(query, opts) do
    if said(@database_key), do: Ash.read(query, opts), else: InMemory.read(query, opts, &fetch/3)
  end

  # The package's rows, as a host would have them in memory by now.
  defp fetch(resource, tenant_id, _wanted) do
    if resource in kept(resource) do
      Process.put(@fetching_key, true)

      with {:ok, records} <- Ash.read(resource, actor: %{system: true}, tenant: tenant_id),
           do: {:ok, Enum.map(records, &InMemory.restore(resource, InMemory.keep(&1)))}
    else
      {:error, "#{inspect(resource)} is not in memory: no action lists it in offline_actions"}
    end
  after
    Process.delete(@fetching_key)
  end

  defp kept(resource) do
    for of <- resource |> Ash.Resource.Info.domain() |> Ash.Domain.Info.resources(),
        Info.resource?(of),
        {_action, read} <- Info.offline_actions(of),
        module <- read,
        uniq: true,
        do: module
  end

  # What this process or one that it works for was told; true when none was.
  defp said(key) do
    [self() | Process.get(:"$callers", [])]
    |> Enum.map(&lookup(&1, key))
    |> Enum.find(true, &is_boolean/1)
  end

  @impl true
  def role_allows?(%{roles: roles}, tenant_id, mode) when is_map(roles) do
    case {Map.get(roles, tenant_id), mode} do
      {nil, _} -> false
      {_role, :read} -> true
      {:tenant_admin, :write} -> true
      {_role, :write} -> false
    end
  end

  def role_allows?(_actor, _tenant_id, _mode), do: false

  @impl true
  def changed(tenant_id, name, key) do
    send(self(), {:resource_changed, tenant_id, name, key})
    :ok
  end

  @impl true
  def actor_id(%{id: id}) when is_binary(id), do: id
  def actor_id(_actor), do: nil

  defp lookup(pid, key) when pid == self(), do: Process.get(key)

  defp lookup(pid, key) when is_pid(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dict} -> with {_, value} <- List.keyfind(dict, key, 0), do: value
      nil -> nil
    end
  end

  defp lookup(_name, _key), do: nil
end
