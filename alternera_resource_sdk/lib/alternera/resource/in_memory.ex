defmodule Alternera.Resource.InMemory do
  @moduledoc """
  Answers an Ash query of a package's resource from records in memory: what a host
  does with `Alternera.Resource.read/2` while its database is away, and what
  `Alternera.Resource.Test.Host` does when a test says that it is.

  The read action's own filter and the resource's policies hold as they do in the
  database. A query may filter and sort on the resource's attributes, limit, offset,
  select, and load its `belongs_to` relationships, with a query of their own. What
  cannot be answered as the database would is refused and not guessed at:

  * what needs more than the records' attributes: a calculation, an aggregate, a filter
    across a relationship, a page, an action with work of its own before or after the
    read;
  * a resource with field policies, or with a policy that is decided record by record,
    unless the read is not authorized;
  * a limit or offset of records sorted by a text, or a filter on what comes before or
    after a text: a database orders texts by its collation. Without a limit, records
    sorted by a text may come in another order.
  """

  alias Ash.Query.BooleanExpression
  alias Ash.Query.Operator
  alias Ash.Query.Operator.GreaterThan
  alias Ash.Query.Operator.GreaterThanOrEqual
  alias Ash.Query.Operator.LessThan
  alias Ash.Query.Operator.LessThanOrEqual
  alias Ash.Query.Ref
  alias Ash.Resource.Info

  @typedoc """
  What the filter says some attributes are equal to, each with the values it may
  have. It narrows what has to be fetched, and more may be given than it asks for.
  """
  @type wanted :: [{atom(), [term()]}]

  @typedoc "Gives a tenant's records of a resource, as `restore/2` makes them."
  @type fetch :: (module(), tenant_id :: String.t(), wanted() ->
                    {:ok, [struct()]} | {:error, term()})

  # Of these, two values are equal in the database when they are the same term.
  @exact [Ash.Type.UUID, Ash.Type.UUIDv7, Ash.Type.String, Ash.Type.Integer, Ash.Type.Atom]

  # What a read may be told. The rest would change the answer without a word.
  @options [
    :actor,
    :tenant,
    :authorize?,
    :tracer,
    :context,
    :scope,
    :load,
    :domain,
    :timeout,
    :not_found_error?
  ]

  @ordering [LessThan, LessThanOrEqual, GreaterThan, GreaterThanOrEqual]
  @texts [:string, :text, :ci_string, :citext]

  @doc "Runs `query` on the records that `fetch` gives."
  @spec read(Ash.Query.t() | module(), keyword(), fetch()) ::
          {:ok, [struct()]} | {:error, Ash.Error.t()}
  def read(query, opts, fetch) do
    query = Ash.Query.new(query)
    opts = expanded(query, opts)

    with :ok <- known(query, opts),
         {:ok, query} <- prepared(query, opts),
         :ok <- answerable(query),
         {:ok, query} <- authorized(query, opts),
         # The policies may have added to the query.
         :ok <- decided(query, opts),
         :ok <- answerable(query),
         tenant_id = to_string(query.to_tenant || query.tenant),
         {:ok, records} <- fetch.(query.resource, tenant_id, wanted(query.filter)),
         {:ok, records} <- matching(query, records),
         {:ok, records} <- loaded(records, query, opts, fetch) do
      {:ok, records}
    else
      {:error, error} -> {:error, Ash.Error.to_ash_error(error)}
    end
  end

  @doc "The attributes of a record, to keep and make the record of again with `restore/2`."
  @spec keep(struct()) :: map()
  def keep(%module{} = record), do: Map.take(record, names(module))

  @doc "The record that `keep/1` was given, without what it had loaded."
  @spec restore(module(), map()) :: struct()
  def restore(module, kept) do
    module
    |> struct(Map.take(kept, names(module)))
    |> Ecto.put_meta(state: :loaded)
  end

  defp names(module), do: module |> Info.attributes() |> Enum.map(& &1.name)

  # -- the query ---------------------------------------------------------------

  # With what `:scope` and a query that was made for an action say.
  defp expanded(query, opts) do
    {scope, opts} = Keyword.pop(opts, :scope)
    opts = if scope, do: Ash.Scope.to_opts(scope, opts), else: opts
    said = Map.take(query.context[:private] || %{}, [:actor, :authorize?])
    said = for {key, value} <- said, value != nil, do: {key, value}
    Keyword.merge(said, opts)
  end

  defp known(query, opts) do
    case Enum.find(opts, fn {key, value} -> key not in @options and value not in [nil, false] end) do
      nil -> :ok
      {:page, _page} -> refused(query, "asks for a page")
      {key, _value} -> refused(query, "is given the option #{key}")
    end
  end

  defp prepared(query, opts) do
    query = if opts[:load], do: Ash.Query.load(query, opts[:load]), else: query
    opts = Keyword.take(opts, [:actor, :tenant, :authorize?, :tracer, :context])

    query =
      if query.__validated_for_action__,
        do: query |> Ash.Query.set_tenant(opts[:tenant] || query.tenant),
        else: Ash.Query.for_read(query, read_action(query), %{}, opts)

    cond do
      not query.valid? -> {:error, query.errors}
      query.tenant == nil -> {:error, "#{inspect(query.resource)} is read without a tenant"}
      true -> {:ok, query}
    end
  end

  defp read_action(%{action: %{name: name}}), do: name
  defp read_action(%{resource: resource}), do: Info.primary_action!(resource, :read).name

  # What is decided on the records that were read, which is not done here.
  defp decided(query, opts) do
    cond do
      not Keyword.get(opts, :authorize?, true) -> :ok
      query.authorize_results != [] -> refused(query, "has a policy decided record by record")
      Ash.Policy.Info.field_policies(query.resource) != [] -> refused(query, "has field policies")
      true -> :ok
    end
  end

  defp authorized(query, opts) do
    if Keyword.get(opts, :authorize?, true) do
      case Ash.can(query, opts[:actor],
             tenant: query.tenant,
             maybe_is: false,
             run_queries?: false,
             alter_source?: true,
             return_forbidden_error?: true
           ) do
        {:ok, true, query} -> {:ok, query}
        {:ok, true} -> {:ok, query}
        {:ok, false, error} -> {:error, error}
        {:ok, _not_sure} -> {:error, Ash.Error.Forbidden.exception([])}
        {:error, error} -> {:error, error}
      end
    else
      {:ok, query}
    end
  end

  defp answerable(query) do
    hooks = [
      query.before_action,
      query.after_action,
      query.before_transaction,
      query.after_transaction,
      query.around_transaction
    ]

    cond do
      query.calculations != %{} -> refused(query, "loads a calculation")
      query.aggregates != %{} -> refused(query, "loads an aggregate")
      query.combination_of != [] -> refused(query, "combines queries")
      query.page -> refused(query, "asks for a page")
      Enum.any?(hooks, &(&1 != [])) -> refused(query, "has work before or after the read")
      not Enum.all?(sorted_by(query), &is_atom/1) -> refused(query, "sorts by a calculation")
      not plain?(query.filter) -> refused(query, "filters on more than its own attributes")
      cut_by_text?(query) -> refused(query, "limits records that it sorts by a text")
      orders_texts?(query.filter) -> refused(query, "filters on the order of texts")
      true -> :ok
    end
  end

  defp sorted_by(query) do
    for list <- [query.sort, query.distinct_sort, query.distinct], by <- list || [] do
      case by do
        {field, _order} -> field
        field -> field
      end
    end
  end

  defp cut_by_text?(%{limit: nil, offset: 0, distinct: distinct}) when distinct in [nil, []],
    do: false

  defp cut_by_text?(query),
    do: Enum.any?(sorted_by(query), &text?(Info.attribute(query.resource, &1)))

  defp orders_texts?(nil), do: false

  defp orders_texts?(filter) do
    Ash.Filter.find(filter, fn
      %operator{left: left, right: right} when operator in @ordering ->
        Enum.any?([left, right], &(match?(%Ref{}, &1) and text?(&1.attribute)))

      _other ->
        false
    end) != nil
  end

  defp text?(%{type: type, constraints: constraints}),
    do: Ash.Type.storage_type(type, constraints) in @texts

  defp text?(_attribute), do: false

  defp plain?(nil), do: true

  defp plain?(filter) do
    not exists?(filter) and
      filter
      |> Ash.Filter.list_refs()
      |> Enum.all?(
        &(&1.relationship_path == [] and match?(%Ash.Resource.Attribute{}, &1.attribute))
      )
  end

  defp exists?(filter) do
    Ash.Filter.find(filter, &(is_struct(&1, Ash.Query.Exists) or is_struct(&1, Ash.Query.Parent))) !=
      nil
  end

  defp refused(query, why) do
    {:error,
     "a read of #{inspect(query.resource)} #{why}, which cannot be answered from memory " <>
       "(Alternera.Resource.InMemory)"}
  end

  defp wanted(%Ash.Filter{expression: expression}), do: wanted(expression)

  defp wanted(%BooleanExpression{op: :and, left: left, right: right}),
    do: wanted(left) ++ wanted(right)

  defp wanted(%Operator.Eq{left: %Ref{attribute: attribute}, right: value}),
    do: exactly(attribute, [value])

  defp wanted(%Operator.In{left: %Ref{attribute: attribute}, right: values})
       when is_list(values) or is_struct(values, MapSet),
       do: exactly(attribute, Enum.to_list(values))

  defp wanted(_other), do: []

  defp exactly(%{type: type, name: name}, values) when type in @exact do
    if Enum.all?(values, &(is_binary(&1) or is_integer(&1) or (is_atom(&1) and &1 != nil))),
      do: [{name, values}],
      else: []
  end

  defp exactly(_attribute, _values), do: []

  # -- the records -------------------------------------------------------------

  # Without the loads, which would ask the database.
  defp matching(query, records) do
    query
    |> Ash.Query.unset([:load, :select])
    |> Ash.Query.apply_to(records, authorize?: false, tenant: query.tenant)
  end

  defp loaded(records, %{load: load} = query, opts, fetch) do
    load
    |> List.wrap()
    |> Enum.reduce_while({:ok, records}, fn load, {:ok, records} ->
      {name, nested} = if is_tuple(load), do: load, else: {load, nil}

      case load_one(records, query, name, nested, opts, fetch) do
        {:ok, records} -> {:cont, {:ok, records}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp load_one(records, query, name, nested, opts, fetch) do
    case Info.relationship(query.resource, name) do
      %{type: :belongs_to, filter: nil} = relationship ->
        load_belongs_to(records, relationship, nested, query, opts, fetch)

      nil ->
        # An attribute: the record has it.
        if Info.attribute(query.resource, name),
          do: {:ok, records},
          else: refused(query, "loads #{name}")

      _other ->
        refused(query, "loads #{name}, which is not a belongs_to without a filter")
    end
  end

  defp load_belongs_to(records, relationship, nested, query, opts, fetch) do
    %{destination: destination, destination_attribute: key, source_attribute: source} =
      relationship

    ids = records |> Enum.map(&Map.get(&1, source)) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    opts = opts |> Keyword.delete(:load) |> Keyword.put(:tenant, query.tenant)

    with {:ok, found} <- destination |> with_keys(nested, key, ids) |> read(opts, fetch) do
      by_key = Map.new(found, &{Map.get(&1, key), &1})
      {:ok, Enum.map(records, &Map.put(&1, relationship.name, by_key[Map.get(&1, source)]))}
    end
  end

  defp with_keys(destination, nested, key, ids) do
    destination
    |> nested_query(nested)
    |> Ash.Query.do_filter([{key, [in: ids]}])
  end

  defp nested_query(_destination, %Ash.Query{} = query), do: query
  defp nested_query(destination, nil), do: Ash.Query.new(destination)
  defp nested_query(destination, load), do: Ash.Query.load(destination, load)
end
