defmodule Alternera.Plugin.Variables do
  @moduledoc """
  The template language of a step's settings: `${…}` placeholders and
  tenant variable references resolved against the data of an exchange, and
  the request facts they read. What only the running pipelines know comes
  through `Plugin.Host`.
  """

  require Logger

  alias Alternera.Plugin.Host
  alias Alternera.Plugin.Input
  alias Alternera.Plugin.JsonPath
  alias Alternera.Plugin.StepOutputs

  @doc """
  Generates a unique request ID with timestamp for tracking.
  """
  def generate_request_id do
    "req-#{System.unique_integer([:positive])}-#{System.system_time(:millisecond)}"
  end

  @doc """
  Resolves variable placeholders in strings with request data:
  `${client_ip}`, `${request_id}`, `${timestamp}`, `${method}` and
  `${path}`; `${key_exchange}` and `${upstream_key_exchange}`, the key
  exchange of the client's and the upstream's connection
  (`request_fact/2`), nothing while it is not known;
  `${client_cert.<field>}` and `${client.<field>}`, a field of
  the verified client certificate or of the signed-in client
  (`request_fact/2`); `${path.<name>}`, the value the pipeline's path template
  matched for `{name}` (`data[:path_params]`, `Pipelines.PathParams`),
  percent-decoded, nothing for a name it did not match;
  `${allowed_methods}`, the methods of the pipelines that
  match the request but for their method condition, as an `Allow` header
  lists them (`"GET, POST"`, empty when none;
  `Pipelines.AllowedMethods`), computed only for a value that names it;
  `${var.<name>}`, the exchange variable `name` from
  `data[:pipeline_vars]` (`Pipelines.Runner`): a string as it is, any
  other JSON value as JSON text, nothing for a variable no step set;
  `${var.<name>.<path>}`, the value at a JSON path inside it
  (`Plugin.JsonPath.dig/2`: text is read as JSON first, a plain map is
  walked by key), read the same way and nothing when the path leads
  nowhere; and
  `${error.<name>}` (`type`, `message`, `step_id`, `status`, `attempt`),
  the error a catch or On error handles, from `data[:pipeline_error]`:
  nothing outside one; `${error.outputs.<name>}`, a value the failed
  step's To rows selected (`Runner.Error`'s `outputs`, by the variable a
  row writes, else its output, `headers.etag`), as a variable is read;
  `${error.step}`, `${error.request}` and `${error.response}`, the failed
  step and its call (`Runner.Error`), and `${error.cause}`, the error an
  On error was handling when it failed itself, each with an optional path
  inside it
  (`${error.response.body.error.message}`), read as a variable with a
  path is; and `${steps.<id>.<output>}`, an earlier step's output in the
  scope `data[:pipeline_steps]` holds (`Plugin.StepOutputs`), with an
  optional key or JSON path after it
  (`${steps.langs.headers.etag}`, `${steps.part.body.value.0.No}`), read
  as a variable is; and `${input.<name>}`, an input of the call the
  pipeline runs in or a wrapper's inner parameter, from
  `data[:pipeline_input]` (`Pipelines.CallInputs`), with an optional path
  after it, read the same way, and `${context.<name>}`, a context value
  the pipeline sees (spec 063), from `data[:pipeline_context]`, likewise;
  likewise. Every placeholder is found in the template as it was written
  and replaced in one pass: a value put in is never read again, so a
  request path, a header a step copied into a variable or an upstream's
  error text that holds `${steps.token.body}` comes out as that text, not
  as what it names. A value without `${` or `{{` is returned as it came:
  most rewritten header values are literals.

  `{{NAME}}` and `{{secret.NAME}}` are tenant variables
  (`Pipelines.TenantVars`), checked against `data[:tenant_vars]`: a plain
  one resolves to its value, a secret one to the reference stamped with
  the exchange's token (the value is put in where the request leaves the
  proxy, `Pipelines.WireSecrets`);
  `data[:allow_secret?]` false refuses a secret reference. The `${…}`
  placeholders apply to the text around the references only, so a
  variable's value is never read as a template. A reference that does not
  resolve raises `Plugin.UnresolvedVariableError`.
  """
  def resolve(value, data) when is_binary(value) do
    if :binary.match(value, "{{") != :nomatch and Host.tenant_var_references?(value) do
      Host.resolve_tenant_vars!(
        value,
        data[:tenant_vars],
        [allow_secret?: Map.get(data, :allow_secret?, true)],
        &resolve_placeholders(&1, data)
      )
    else
      resolve_placeholders(value, data)
    end
  end

  def resolve(value, _data), do: value

  defp resolve_placeholders(value, data) do
    case :binary.match(value, "${") do
      :nomatch -> value
      _found -> substitute_variables(value, data)
    end
  end

  # One pattern for every placeholder, so a template is scanned once and
  # a value put in is never scanned again (a client's path holding
  # `${steps.token.body}` stays that text). Text that only looks like one
  # (`${unknown}`, `${var.}`) is left as it is.
  @placeholder ~r/\$\{(?:var\.[A-Za-z_][A-Za-z0-9_]{0,63}(?:\.[^}]*)?|error\.(?:type|message|step_id|status|target|attempt|outputs\.[A-Za-z0-9_][A-Za-z0-9_.-]{0,319}|(?:step|request|response|cause|answer)(?:\.[^}]*)?)|client_ip|request_id|timestamp|method|(?:upstream_)?key_exchange|path(?:\.[A-Za-z_][A-Za-z0-9_]{0,63})?|client_cert\.[a-z_]{1,32}|client\.[a-z_]{1,32}|allowed_methods|steps\.[A-Za-z0-9][A-Za-z0-9_-]*\.[A-Za-z_][A-Za-z0-9_]*(?:\.[^}]*)?|(?:input|context)\.[A-Za-z_][A-Za-z0-9_]{0,63}(?:\.[^}]*)?)\}/

  @error_fields ~w(type message step_id status target attempt)
  @step_output StepOutputs.template()

  defp substitute_variables(value, data) do
    # Computed once however often the template names it: the scan matches
    # the tenant's pipelines again.
    data =
      if String.contains?(value, "${allowed_methods}"),
        do: Map.put(data, :__allowed_methods__, Host.allowed_methods(data)),
        else: data

    # A value read at several paths is read as JSON once.
    JsonPath.decoding_once(fn ->
      Regex.replace(@placeholder, value, fn "${" <> rest ->
        placeholder(binary_part(rest, 0, byte_size(rest) - 1), data)
      end)
    end)
  end

  defp placeholder("var." <> spec, data) do
    {name, path} = name_and_path(spec)

    case exchange_variable(data[:pipeline_vars], name, path) do
      nil -> ""
      text when is_binary(text) -> text
      other -> Jason.encode!(other)
    end
  end

  defp placeholder("error." <> spec, data), do: error_placeholder(spec, data[:pipeline_error])
  defp placeholder("client_ip", data), do: request_fact(:client_ip, data)
  defp placeholder("request_id", data), do: request_fact(:request_id, data)
  defp placeholder("timestamp", data), do: to_string(request_fact(:timestamp, data))
  defp placeholder("method", data), do: request_fact(:method, data)
  defp placeholder("path", data), do: request_fact(:path, data)

  # `${key_exchange}` and `${upstream_key_exchange}`: how the client's and
  # the upstream's connections agreed their keys, in the words a
  # `key_exchange` condition compares; nothing while it is not known (the
  # upstream before it is dialed).
  defp placeholder("key_exchange", data), do: request_fact(:key_exchange, data) || ""

  defp placeholder("upstream_key_exchange", data),
    do: request_fact(:upstream_key_exchange, data) || ""

  # `${path.<name>}`: a value the pipeline's path template matched
  # (`Pipelines.PathParams`, the request's `:path_params`), decoded;
  # nothing for a name it did not match, as for a variable no step set.
  defp placeholder("path." <> name, data), do: Map.get(data[:path_params] || %{}, name) || ""

  # `${client_cert.<field>}`: a field of the verified client certificate a
  # reverse site asked for (`request_fact(:client_cert, …)`); nothing
  # without one, or for a field it does not have. `sans` reads as its
  # names joined with a comma.
  defp placeholder("client_cert." <> field, data) do
    cert = request_fact(:client_cert, data) || %{}

    case Enum.find(cert, fn {key, _} -> to_string(key) == field end) do
      {_key, names} when is_list(names) -> Enum.join(names, ",")
      {_key, nil} -> ""
      {_key, text} -> to_string(text)
      nil -> ""
    end
  end

  # `${client.<field>}`: a field of the signed-in client
  # (`request_fact(:client, …)`); nothing for an anonymous client, nor for a
  # field it does not have. `groups` and `scopes` read as their names
  # joined with a comma, as a certificate's `sans` do.
  defp placeholder("client." <> field, data) do
    case Map.get(request_fact(:client, data) || %{}, field) do
      names when is_list(names) -> Enum.join(names, ",")
      nil -> ""
      text -> text
    end
  end

  defp placeholder("allowed_methods", data), do: data[:__allowed_methods__]

  # An earlier step's output (`Plugin.StepOutputs`), read as a variable
  # is: a string as it is, any other value as JSON, nothing when missing.
  defp placeholder("steps." <> _spec = spec, data) do
    [_whole, id, output | rest] = Regex.run(@step_output, "${" <> spec <> "}")
    segments = JsonPath.segments(List.first(rest, ""))
    StepOutputs.fetch(data[:pipeline_steps], {id, output}, segments) |> as_text()
  end

  # `${input.<name>}`, an input of the call the pipeline runs in or an
  # inner parameter (`Pipelines.CallInputs`), and `${context.<name>}`
  # (spec 063), each with an optional path.
  defp placeholder("input." <> spec, data), do: input(data[:pipeline_input], spec)
  defp placeholder("context." <> spec, data), do: input(data[:pipeline_context], spec)

  defp input(source, spec) do
    {name, path} = name_and_path(spec)
    Input.fetch(source, name, JsonPath.segments(path)) |> as_text()
  end

  # A name holds no dot, so the first dot starts the path.
  defp name_and_path(spec) do
    case :binary.split(spec, ".") do
      [name] -> {name, ""}
      [name, path] -> {name, path}
    end
  end

  defp error_placeholder(spec, error) do
    fields = error_fields(error)

    case spec do
      name when name in @error_fields ->
        case Map.get(fields, name) do
          nil -> ""
          text -> to_string(text)
        end

      # A selected value reads as a variable does: a string as it is, any
      # other JSON value as JSON text, nothing when absent.
      "outputs." <> name ->
        outputs = Map.get(fields, "outputs")

        case if(is_map(outputs), do: Map.get(outputs, name)) do
          nil -> ""
          text when is_binary(text) -> text
          other -> Jason.encode!(other)
        end

      # The failed step and its call, whole or at a path inside, read as a
      # variable with a path is.
      detail ->
        {name, path} = name_and_path(detail)

        case exchange_variable(fields, name, path) do
          nil -> ""
          text when is_binary(text) -> text
          other -> error_detail_json(other)
        end
    end
  end

  defp as_text({:ok, nil}), do: ""
  defp as_text({:ok, text}) when is_binary(text), do: text
  defp as_text({:ok, other}), do: Jason.encode!(other)
  defp as_text(:error), do: ""

  @request_facts [:path, :method, :request_id, :timestamp, :client_ip, :client_cert, :client]
  @key_exchange_facts [:key_exchange, :upstream_key_exchange]

  @typedoc "A request fact `request_fact/2` reads."
  @type request_fact ::
          :path
          | :method
          | :request_id
          | :timestamp
          | :client_ip
          | :client_cert
          | :client
          | :key_exchange
          | :upstream_key_exchange

  @doc "The request facts, in the order a script's `req` lists them (`Plugins.Script`)."
  @spec request_facts() :: [request_fact()]
  def request_facts, do: @request_facts

  @doc """
  The request facts `${client_ip}`, `${request_id}`, `${timestamp}`,
  `${method}` and `${path}` resolve to, read from `request` (a request
  map, or the data `resolve/2` gets): a Script's `req` reads the
  same (`Plugins.Script`). `:path` is the request's `path`, without the
  query, as the exchange holds it at that point (after an earlier
  Rewrite of it); `:timestamp` the current Unix time in seconds, an
  integer. A request without one reads `"unknown"`, a new
  `generate_request_id/0`, `"GET"` or `"/"`. `:client_cert` is the
  verified client certificate's identity a reverse site asked for, a map
  of `subject`, `issuer`, `common_name`, `sans`, `serial`, `fingerprint`
  and `not_after`, or `nil` without one. `:client` is the client the
  request signed in as, read from its `auth_info`, or `nil` for an
  anonymous one: a map of `id` (the registered client's), `name`, `method`
  (how it signed in: `api_key`, `jwt`, `client_certificate`, or the forward
  door's method), `subject` and `issuer` (the token's, for a token
  subject), and `groups` and `scopes` (lists), each left out when the
  client has none, and `ref`, its `client_ref/2`. A request has signed in
  when it is a registered client's, at either door, or carries a token
  whose subject no client claims, as for a pipeline's access block
  (`Pipelines.Access`). `:key_exchange` and `:upstream_key_exchange` are
  the key exchange of the client's and of the upstream's connection, as a
  `key_exchange` condition compares them: `"post_quantum"`, `"classical"`
  (TLS 1.3 with a classical group), `"tls12"` or `"none"` (no TLS), or
  `nil` while it is not known (the upstream before it is dialed). They are
  not in `request_facts/0`.
  """
  @spec request_fact(request_fact(), map() | nil) ::
          String.t() | integer() | map() | nil
  def request_fact(:timestamp, _request), do: System.system_time(:second)
  def request_fact(:client_ip, request), do: fact(request, :client_ip) || "unknown"
  def request_fact(:request_id, request), do: fact(request, :request_id) || generate_request_id()
  def request_fact(:method, request), do: fact(request, :method) || "GET"
  def request_fact(:path, request), do: fact(request, :path) || "/"
  def request_fact(:client_cert, request), do: fact(request, :client_cert)
  def request_fact(:client, request), do: client(fact(request, :auth_info))

  def request_fact(name, request) when name in @key_exchange_facts,
    do: text(fact(request, name))

  defp fact(request, key) when is_map(request), do: Map.get(request, key)
  defp fact(nil, _key), do: nil

  defp client(%{} = auth_info) do
    client_id = text(Map.get(auth_info, :client_id))
    subject = if Map.get(auth_info, :method) == :jwt, do: text(Map.get(auth_info, :subject))

    if client_id || subject do
      %{
        "id" => client_id,
        "name" => text(Map.get(auth_info, :display_name)),
        "method" => text(Map.get(auth_info, :method)),
        "subject" => subject,
        "issuer" => subject && text(Map.get(auth_info, :token_iss)),
        "groups" => names(Map.get(auth_info, :groups)),
        "scopes" => names(Map.get(auth_info, :scopes)),
        "ref" => client_ref(auth_info, nil)
      }
      |> Map.reject(fn {_key, value} -> value == nil end)
    end
  end

  defp client(_auth_info), do: nil

  # A mapped subject is at most 500 characters; an unmapped one is the
  # issuer's, unchecked, so a longer one is keyed by its digest.
  @subject_key_cap 500

  @doc """
  The reference that names one client, for what is counted per client (a
  usage plan) and for `${client.ref}`: `client:<client_id>` for a registered
  client, whichever credential it signed in with;
  `subject:<trusted_issuer_id>:<subject>` for a token whose subject no
  client claims, a subject over
  #{@subject_key_cap} bytes replaced by `sha256:<hex>` of it; otherwise
  `address:<client_ip>`, from `client_ip` (text or an address tuple), or
  `nil` without one. An internal replay (`method: "internal"`) has none.
  """
  @spec client_ref(map() | nil, String.t() | tuple() | nil) :: String.t() | nil
  def client_ref(%{method: "internal"}, _client_ip), do: nil

  def client_ref(%{client_id: id}, _client_ip) when is_binary(id) and id != "",
    do: "client:" <> id

  def client_ref(%{method: :jwt, trusted_issuer_id: issuer_id, subject: subject}, _client_ip)
      when is_binary(issuer_id) and is_binary(subject) and subject != "",
      do: "subject:" <> issuer_id <> ":" <> subject_key(subject)

  def client_ref(_auth_info, client_ip), do: address_key(client_ip)

  defp subject_key(subject) when byte_size(subject) <= @subject_key_cap, do: subject

  defp subject_key(subject),
    do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, subject), case: :lower)

  defp address_key(ip) when is_binary(ip) and ip != "", do: "address:" <> ip

  defp address_key(ip) when is_tuple(ip) do
    case :inet.ntoa(ip) do
      {:error, :einval} -> nil
      text -> "address:" <> List.to_string(text)
    end
  end

  defp address_key(_ip), do: nil

  defp text(value) when is_binary(value) and value != "", do: value

  defp text(value) when is_atom(value) and value not in [nil, true, false],
    do: Atom.to_string(value)

  defp text(_value), do: nil

  defp names([_ | _] = list), do: Enum.filter(list, &is_binary/1)
  defp names(_value), do: nil

  # Resolved while a failure is answered, so it never raises: a term JSON
  # cannot encode reads as its inspection.
  defp error_detail_json(value) do
    case Jason.encode(value) do
      {:ok, json} ->
        json

      {:error, reason} ->
        Logger.warning("An ${error.…} value could not be encoded as JSON: #{inspect(reason)}")
        inspect(value)
    end
  end

  defp error_fields(%{__struct__: _} = error), do: error |> Map.from_struct() |> error_fields()

  # The cause (the error an On error was handling when it failed) reads as
  # the error does, one level deep.
  defp error_fields(%{} = error) do
    Map.new(error, fn
      {key, %{__struct__: _} = cause} when key in [:cause, "cause"] ->
        {"cause", cause |> Map.from_struct() |> Map.delete(:cause) |> error_fields()}

      {key, value} ->
        {to_string(key), value}
    end)
  end

  defp error_fields(_none), do: %{}

  defp exchange_variable(vars, name, ""), do: Map.get(vars || %{}, name)

  defp exchange_variable(vars, name, path) do
    with {:ok, value} <- Map.fetch(vars || %{}, name),
         {:ok, found} <- JsonPath.dig(value, JsonPath.segments(path)) do
      found
    else
      :error -> nil
    end
  end
end
