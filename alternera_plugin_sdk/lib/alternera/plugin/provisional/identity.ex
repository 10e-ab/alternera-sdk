defmodule Alternera.Plugin.Provisional.Identity do
  @moduledoc """
  Provisional: added for Pass client identity, and a change to it needs a changelog
  line but no new major (the repository's `CHANGELOG.md`).

  The exchange's signed-in client, as the application knows it, through
  `Alternera.Plugin.Host`:

    * `client/3` answers the claims of a token naming the client for
      `audience`, valid `lifetime_seconds` (string keys; `"sub"` is the
      client), or `:anonymous` when no one signed in. The host reads the
      exchange's sign-in from the context;
    * `sign/2` signs those claims with the tenant's key: `{:ok, token}`, a
      JWT an upstream checks against the tenant's published key set, or
      `{:error, message}`.

  A preview signs nothing: the plugin reads `context.dry_run?` and writes
  what the header would hold instead.
  """

  alias Alternera.Plugin.Host

  @doc "The token's claims for the exchange's client, or `:anonymous`."
  @spec client(map(), String.t(), pos_integer()) :: {:ok, map()} | :anonymous
  def client(context, audience, lifetime_seconds)
      when is_binary(audience) and is_integer(lifetime_seconds) and lifetime_seconds > 0,
      do: Host.impl().client_claims(context, audience, lifetime_seconds)

  @doc "Signs `claims` with the tenant's key."
  @spec sign(map(), map()) :: {:ok, String.t()} | {:error, String.t()}
  def sign(context, claims) when is_map(claims),
    do: Host.impl().sign_client_identity(context, claims)
end
