defmodule Alternera.Resource.Sample.EachRecord do
  @moduledoc false
  # A policy check that is decided on the records that were read.
  use Ash.Policy.Check

  @impl true
  def describe(_opts), do: "each record is looked at"

  @impl true
  def type, do: :manual

  @impl true
  def strict_check(_actor, _context, _opts), do: {:ok, :unknown}

  @impl true
  def check(_actor, records, _context, _opts), do: Enum.take(records, 0)
end

defmodule Alternera.Resource.Sample.Guarded do
  @moduledoc false
  # No resource of a package: policies that a read from memory has to refuse.
  use Ash.Resource,
    domain: Alternera.Resource.Sample.Guarding,
    authorizers: [Ash.Policy.Authorizer]

  attributes do
    uuid_primary_key :id
    attribute :tenant_id, :string, public?: true
    attribute :margin, :integer, public?: true
  end

  multitenancy do
    strategy :attribute
    attribute :tenant_id
  end

  actions do
    defaults [:read]
    read :checked
  end

  policies do
    policy action(:read), do: authorize_if(always())

    policy action(:checked) do
      access_type :runtime
      authorize_if Alternera.Resource.Sample.EachRecord
    end
  end

  field_policies do
    field_policy :margin, do: forbid_if(always())
    field_policy :*, do: authorize_if(always())
  end
end

defmodule Alternera.Resource.Sample.Guarding do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Alternera.Resource.Sample.Guarded
  end
end
