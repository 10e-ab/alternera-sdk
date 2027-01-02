# Writing a plugin

A plugin is a step in a pipeline. It is an Elixir module in a Mix project of its
own, in any BEAM language behind a thin Elixir module, and it is built into your
proxy. There is no loading at run time: add it to the plugins file and rebuild.

Reference data (currencies, units of measure, VAT codes) that tenants keep
records of is a resource package instead: see
[Writing a resource package](writing-resource-packages.md).

## The project

The SDK is under the Apache License 2.0, so a plugin is yours to license as
you choose.

```elixir
# mix.exs
defp deps do
  [
    {:alternera_plugin_sdk, "~> 0.10.3"},
    # For the step editor (`editor/0`), unless the plugin names one of the
    # proxy's built-in editors:
    {:alternera_plugin_editor, "~> 0.10.1"}
  ]
end
```

Inside a proxy build these resolve to the proxy's own copies.
[`example_plugin/`](../example_plugin) is a small plugin to copy, with its
tests.

```elixir
defmodule MyPlugin do
  use Alternera.Plugin,
    sdk: 1,
    id: "my_plugin",
    name: "My plugin",
    description: "Copies one place of the exchange to another.",
    settings: :cast

  alias Alternera.Plugin.{Inputs, Location, Settings}

  @impl true
  def settings_schema,
    do: [
      Location.schema_field("source", "The place to read.", role: :location),
      Location.schema_field("target", "The place to write.", role: :target)
    ]

  # Only settings that passed the schema get here: both places parse.
  @impl true
  def settings_opts(%Settings{locations: locations}),
    do: {:ok, %{from: locations[["source"]], to: locations[["target"]]}}

  @impl true
  def call(inputs, opts, _context) do
    case Inputs.read(inputs, opts.from) do
      {:ok, value} -> {:ok, [{opts.to, value}]}
      :missing -> {:skip, "nothing to copy"}
      {:error, message} -> {:error, "unreadable_value", message}
    end
  end

  @impl true
  def describe(_settings), do: "my plugin"
end
```

`sdk:` is the major version of the contract the plugin was written against.
The `use` option defaults to the major of the SDK the plugin compiles with,
which is right only for the proxy's own plugins: the proxy refuses to boot
with a plugin from another Mix project that does not name it, or that names
another major. Always write it.

`directional: true` says the step's settings take a `"direction"`
(`"request"` or `"response"`): the step does not store one, because the
section it sits in gives it, and the proxy puts it into the settings before
`init/1` sees them.

### Settings from the schema

`settings: :cast` makes `settings_schema/0` the one declaration of what
the settings may hold. `use` writes `init/1` and `load/1`: they check the
settings against the schema (`Alternera.Plugin.Settings.cast/3`), then
hand what passed to the plugin's `settings_opts/1`, which turns it into
the step's opts. A plugin that also writes `init/1` or `load/1`, or no
`settings_opts/1`, does not compile.

The check refuses a key the schema does not list, a value of the wrong
type, an enum value it does not list, a number outside `range`, a
location that does not parse or that the step's direction cannot read or
write, a To row that does not parse, a missing required field (unless a
Configuration step may fill it), and a broken rule. It fills in each
`default`. A number stored as text, as a form post stores it, is read as
its number (0.10.1): for an `:integer`, a string that is, trimmed, an
optional sign and digits (`"5"`, `" 404"`); for a `:number`, also a
decimal with digits on both sides of its point (`"2.5"`). `range`
applies to the number and `values` holds it; `raw` and the stored
settings keep the text. Other text (`"5s"`, `"1e3"`, `".5"`, `"5.0"` for
an `:integer`) is refused. Each error is an `Alternera.Plugin.SettingError` with its path
in the settings, so the step editor shows it at its field; `init/1`
answers them as words (`"case must be upper or lower"`, `"Set value 2:
to: …"`). The schema keys it reads (`default`, `min_length`,
`max_length`, `pattern`, `trim`, `min_items`, `max_items`, `kinds`,
`allows`, `max_bytes`, `null`, `additional`, `rules`) are listed under
`t:Alternera.Plugin.schema_field/0`.

What one field cannot say goes in rules, `settings_rules/0` for the top
level and `rules:` beside a `:map`'s or a list item's `fields`:

```elixir
@impl true
def settings_rules,
  do: [{:together, ["calls", "per_ms"]}, {:at_least_one, [["calls", "per_ms"], "max_concurrent"]}]
```

`settings_opts/1` keeps the checks no schema says (a JSON Schema
compiles, two rows do not name one place), returning
`{:error, [SettingError.new(["values", 2, "to"], "…")]}` so the error lands
at its field; plain strings land in the step's error box.

`load/1` is lenient with stored settings: it drops a key the schema no
longer lists, an optional value that no longer passes and a list row with
anything wrong in it, and names each in what it skipped; a wrong
direction, a missing required top-level field, a broken top-level rule or an error from
`settings_opts/1` outside a row still refuses the step; an error
`settings_opts/1` keys inside a list row skips that row like a schema
error, and the hook runs again on the rest (`init/1` refuses both). It
never edits the stored
settings, so a kept row keeps its stored index: a list in `values` holds
only the kept rows, and a plugin that names a row by its index (a
template's path, an error's key) walks the list with
`Settings.rows(cast, ["properties"])`, which gives each row with its
stored index, never `Enum.with_index/1`:

```elixir
for {row, index} <- Settings.rows(cast, ["properties"]),
    do: {row["name"], ["properties", index, "value"]}
```

### The step editor

`editor/0` returns the step editor, a LiveComponent of the plugin's own
(`Alternera.Plugin.Editor` documents it, and needs
`alternera_plugin_editor`), or `{:builtin, id}` for one of the editors the
proxy holds. A `settings: :cast` plugin that leaves it out gets
`Alternera.Plugin.Editor.Default`, which draws the schema: enums,
booleans, numbers, text, a location keyed `source` or `target`, a To list
and objects of those. The build stops when the schema holds a field it
cannot draw (a `:json`, a `:list` of rows, a JSON Schema); write an editor
then. The SDK only names the module: the plugin depends on
`alternera_plugin_editor` for it, as for any editor of its own.

An editor of its own starts with `use Alternera.Plugin.Editor`, which
brings `update/2`, the read-only guard and `put_settings/2` (from
`Alternera.Plugin.Editor.Base`; a bare `import Alternera.Plugin.Editor`
does not bring it), and finds a
field's error by key in the `setting_errors` prop (`RowErrors.at/2`), with
the words in `errors` as the fallback. It may draw most fields with
`Alternera.Plugin.Editor.Default.field/1` and only one its own way.

Without `settings: :cast` a plugin writes `init/1` itself, as before, and
`editor/0` is required. `Alternera.Plugin` documents every callback; those
it lists in `@optional_callbacks` may be left out.

### The admin panel

A plugin that holds something for the whole installation (files it loaded,
a cache, a connection) may show it to whoever administers the installation,
with what can be done about it: a panel of its own on the proxy's page of
plugins, under the plugin's name. It is optional and provisional. The
plugin adopts `Alternera.Plugin.Provisional.Admin` and names the panel:

```elixir
@behaviour Alternera.Plugin.Provisional.Admin

@impl Alternera.Plugin.Provisional.Admin
def admin_panel, do: MyPlugin.AdminPanel
```

The panel is a LiveComponent that starts with
`use Alternera.Plugin.Editor.AdminPanel` (in `alternera_plugin_editor`),
which documents its props. Four things to know before writing one:

- The proxy shows it for the installation only, never for one tenant.
- `read_only` says whether the user may act. The base refuses every event
  while it is true, and it is true until the proxy says otherwise; the
  panel draws no control that changes something then.
- `held_steps/1` gives the plugin's own steps as every tenant's pipelines
  hold them, with their settings, so a panel can name the pipelines an
  action touches. The proxy reads every pipeline for it: ask once and
  after a change, not on every render.
- The proxy runs a panel apart from its page and mounts it again, new,
  after it failed or the page reconnected: what a panel shows comes from
  the plugin, not from what the panel held.

The contract kit checks that `admin_panel/0` names a LiveComponent. A
panel that does not is logged and not shown; the plugin is still listed.

### Installation settings

Some settings belong to the installation, not to a step: what the process
needs to start or what is a fact about the machine (a host's root and
pool, a cache directory, a limit, a reference to a secret). A plugin
declares their shape with the optional `installation_schema/0`, in the
same schema language:

```elixir
@impl true
def installation_schema do
  [
    %{key: "root", type: :string, required: true, description: "Where the host lives."},
    %{key: "protocol", type: :enum, required: false, default: :frames,
      values: [:frames, :http2], description: "How calls reach it."},
    %{key: "token", type: :string, required: false, secret: true,
      description: "The registry's token."}
  ]
end
```

The proxy reads the installation's settings file (a YAML file, a section
per package keyed by its application name, `my_plugin:`), checks the
section against the schema with `Alternera.Plugin.Installation.check/3`
before anything starts, refuses to start on any error, each named by its
path (`my_plugin.root is required`), and puts the values into the
package's application environment: the plugin reads them with
`Application.get_env(:my_plugin, :root)`. Objects come as maps with atom
keys, and an `:enum` of atoms takes their names from the file
(`protocol: http2` is `:http2`). A field marked `secret: true` (a
`:string`, or a `:map` without `fields` whose values are all credentials)
is never shown or logged. A plugin without the callback takes no section.

A package that holds settings but is no plugin (a runtime its plugins
share) puts the callback on a module with
`@behaviour Alternera.Plugin.Installation` and names it in its
application environment (`application: [env: [installation_schema:
MyRuntime.Installation]]`).

## Inputs in, writes out

A step is `call/3`: it reads through the inputs and returns what to write, and
the proxy writes it. Give the settings fields a `role` in `settings_schema/0`
(`:location` for a place the step reads, `:target` for one it writes,
`:template` for text with `${…}`). The step's phase, and what the editor and the
save's checks ask about it, follow from the roles; `signature/2` adds what
they cannot say. A step whose settings touch nothing (a fixed answer) runs in
its side's head phase.

What the roles cannot say about how the step runs, you state as thirteen trait
options of `use`, each `true` or `false` (the default):

```elixir
use Alternera.Plugin, ..., any_phase: true, stoppable: true
```

- `any_phase:` the step runs wherever the pipeline reaches it, a body phase
  with no body included (a step that answers or fails).
- `body_required:` the step runs, to fail, on a body the proxy could not hold;
  its context's `unheld` says why.
- `runs_bodiless:` with `body_required:`, the step also runs on a message
  that has no body by the protocol (a 204, a 304, the response to a HEAD).
- `stoppable:` the step keeps to its time itself, so the proxy's watchdog does
  not stop it.
- `run_in_task:` the step runs in a task the proxy can kill.
- `inline:` the step always returns in time and leaves nothing behind in its
  process, so the proxy may run it in the connection's own process, which is
  faster. Nothing can stop it there: see below before you set it.
- `body_handles:` a body held in a file reaches the step as a handle, not
  read into memory.
- `own_body_handle:` as `body_handles:`, for the step's own body in a body
  phase only; the rest of its view is read for it.
- `exchange:` the step reads the exchange as a whole, beyond the places its
  settings name.
- `writes_url:` the step may write the request's URL.
- `tenant_vars:` the step gets the tenant's variables even when no template of
  its settings references one, for text it resolves at run time.
- `checks_head:` a step that reads its side's body runs on the head too, at
  its place among the head steps, for what it can check without the body.
  `context.phase` says which run it is; a `carry` its head run returns in
  `extra` reaches its body run as `context.carried`. A configurable enum may
  then list `skips_head` and `skips_body`: values a Configuration step sets
  to leave one run out.
- `json_doc:` the step reads and edits its own body through the body's JSON
  document (`Inputs.edit_json/3`), never as text, so a body held in a file
  is edited over the file.

### Steps that run inline

By default your step runs in a process the proxy can kill. If it hangs, the
proxy stops it and the client gets an answer. You need to do nothing for that.

Handing the work to that process costs more CPU than a small step does. With
`inline: true` the proxy may run the step in the connection's own process
instead. Set it only when every `call/3`:

- returns within `context.time_left_ms`. Its work is small for any settings,
  and for a message, variables and step outputs of up to 64 KiB (the proxy
  runs a step on more than that elsewhere), and every wait has a timeout taken
  from `time_left_ms`. A regular expression a user wrote does not qualify: it
  can backtrack for seconds. Nor does a list of settings of any length applied
  to every element of the body.
- leaves the process as it found it: no message that can still arrive, no
  link, no monitor, and exits not trapped.
- receives only messages it asked for, by a reference of its own. The
  process's mailbox also holds the connection's messages.

If the step raises, throws or exits, it fails as any other step does.

When the settings decide, define `inline?/1`. It gets the prepared settings of
one step, when the pipeline is prepared and not per request:

```elixir
use Alternera.Plugin, ..., inline: true

def inline?(%{actions: actions}),
  do: not Enum.any?(actions, &(&1["action"] == "regex_replace"))
```

An `inline?/1` that raises is logged and counts as no promise.

A step that breaks the promise holds its client's connection until it returns.

`call/3` answers `{:ok, writes}` (or with a summary for the execution row,
or a summary and an `extra` map: `outputs` the step's named outputs,
`directives` for the rest of the exchange, `calls` the last
`Provisional.Calls` handle, `record` what a played preview saves and `carry`
for a `checks_head:` step's body run),
`{:ok, inputs}` (or with a summary) after writing into its inputs with
`Inputs.with_write/3`, which spares the proxy writing them a second time,
`{:respond, answer, writes}` to answer the exchange, `{:refuse, type,
message, retry_in_ms}` with a type `refuses: %{type => status}` declares,
`{:skip, reason}`, `{:return, value}`, or a failure: `{:error, type,
message}`, or `{:error, type, message, %{status: status, outputs: values}}`
(either key optional) for the status of the error answer and the step's
outputs as it failed. A plugin with `refuses:` gets an `on_refusal` setting
on each step: fail, or answer with the refusal and skip to After. Anything
else fails the step `invalid_result`, and the proxy logs it.

Every write `call/3` returns is checked in production too: its kind (a
variable, a request header, the response status …) must be one the
signature writes, or the step fails `invalid_result`. The recording masks
secrets in the parts a step declares it writes, so a write outside them
would escape it.

A step with outputs (`outputs/0`: what later steps read as
`${steps.<id>.<name>}`) returns them as `{:ok, writes, summary, %{outputs:
values}}`, every name one `outputs/0` registers. It never writes its own To
rows: put the list in the schema with `Targets.schema_field/2`, and the
proxy writes each row from the outputs, and from a failure's `outputs` picks
what the rows name. The proxy's Validate step is written this way.

A template is resolved by where it sits in the settings, not by its text:
`Inputs.resolve(inputs, ["values", 0, "value"])`. A field with `secrecy:
:plain` (text a client sees, such as an answer's body) refuses a
`{{secret.…}}` reference there.

When the schema cannot name what the step writes, because the place is
known only at run time (a header a tenant's profile names, a variable a
script picks), define `signature(settings, derived)` and add to the
derived signature, for example `Signature.part_entry(:request_headers)`
for any request header. It may only add; the phase follows from the
result.

In tests (`config :alternera_plugin_sdk, :strict_inputs, true`) a read or
a write at a place the signature does not declare raises, so a schema that
under-declares shows up in your own suite. The proxy's Set step is written
this way.

## Holding the rest of the exchange

A step that stands in Before and wraps what follows (a gate, a cache) also
defines `leave/3`. Its `call/3` answers `{:hold, state}` to let the rest run
inside it, and `leave/3` gets `state` back exactly once with how the exchange
ended, at the step's Close in After. `{:respond, answer, []}` answers the
exchange itself, and After runs from below the Close. The SDK leaves such a step
out of a dry run and a pipeline test (`previews: :enter` runs it there too) and
answers `sides/0`.

```elixir
  use Alternera.Plugin, ..., refuses: %{"throttled" => 429}

  @impl true
  def call(_inputs, opts, context), do: {:hold, take(opts, context.time_left_ms)}

  @impl true
  def leave(taken, _outcome, _context), do: give_back(taken)
```

`leave/3` reads the exchange as it stands at the Close through
`context.inputs`, as `call/3` reads its inputs. It may also answer
`{:observe_body, {module, state}, summary}` to see the response body as it
goes to the client: `module` implements `Alternera.Plugin.BodyObserver`
(`open/2` with the head that goes out, if it wants it, then `chunk/2`, and
once either `finish/2` or `abort/2`, the abort also when the exchange ended
before any body went out). The Throttle and Circuit breaker packages are written this way;
the proxy's Throttle and Circuit breaker containers call the same plugins
around each outbound call inside them.

`Alternera.Plugin.Test.step!/2` and `run_step/4` run a step as the proxy
does, and `release/3` gives back what it held.

Four optional files go beside the module, each a path relative to the
plugin's file, read at compile time and embedded in it:

```elixir
  use Alternera.Plugin,
    ...,
    docs: "docs/my_plugin.md",
    guide: "docs/guide.md",
    recipes: "docs/recipes.md",
    migration_guides: "docs/migration_guides.md"
```

- `docs:` is the plugin's page of the proxy's user guide, served as
  `plugin-<id>`: Markdown with front matter (`title`, `section: Pipeline
  plugins`, `summary`), which the contract test checks.
- `guide:` is what a model reads about the plugin's steps: the proxy's
  `get_pipeline_guide` serves it under the plugin's id after the
  catalogue's entry (sides, settings keys). A few lines on what the
  settings mean and how the step is paired or placed.
- `recipes:` is whole pipelines with their tests, in the format of the
  proxy's own recipes: a `#####` heading,
  a one-line description with `category:` and `labels:` lines, a pipeline
  in a `yaml` block and its tests in another. The proxy indexes them as
  `recipe:<plugin id>/<slug>`, finds them by a query beside its own, and
  runs each through its save check in CI; the Assistant tab's Recipes
  sub-tab lists them with the plugin's id. `Alternera.Plugin.Recipes`
  reads the file, and a file it cannot index fails the build naming the
  recipe. The SDK's contract test checks both files.
- `migration_guides:` is guides for a user bringing an integration from
  another platform, in the format `Alternera.Plugin.MigrationGuides` reads.
  The proxy serves them as `migrate:<plugin id>/<slug>` and finds them by a
  query naming the platform or its words; a file it cannot index fails the
  build, and the contract test checks it.

## Streaming a body

A plugin that can work on a body as it passes is declared with
`use Alternera.Plugin, streams: true`, and its `call/3` answers
`{:stream, first, {MyFilter, state}, writes}`. `MyFilter` implements
`Alternera.Plugin.BodyFilter`: `chunk/2` for each piece, `finish/1` with
`{:ok, last, summary}`, or `{:skip, last, reason}` when the step took no part,
and an optional `abort/2` that frees what the filter holds when the stream ends
early. `first` goes out before the body, and `writes` may set only the
message's `Content-Type`, since the head is sent before the body. The proxy
feeds the same filter a held body too, so the step has one code path.

The step reads and writes its own body, and says so in `signature/2`:

```elixir
@impl true
def signature(_settings, derived) do
  side = Location.phase_side(derived.direction || :request)
  own = %{location: Location.own_body_at(side), at: []}
  %{derived | reads: derived.reads ++ [own], writes: derived.writes ++ [own]}
end
```

A filter that skips must have passed its input on unchanged; the contract test
checks this over a set of bodies, plus any given as `stream_bodies:`. An
optional `stream_hold(opts)` names a reason the step must hold the body with
those settings.

## Processes of its own

A plugin that needs processes (a pool, a cache owner, OS processes behind
ports) starts them from its own OTP application: `mod:` in its `mix.exs`, a
supervisor of its own. A dependency's application starts before the proxy's,
so its processes are up before any pipeline runs a step. The proxy has no
callback for a plugin's children and needs none.

A plugin whose processes serve its steps over HTTP on this node claims a host
suffix under `.internal` (`Alternera.Plugin.Provisional.Upstream`): the
SSRF guard then refuses those names to everyone, and the plugin's own calls
(`Alternera.Plugin.Provisional.Outbound` with `upstream:`) reach its
processes where it says, recorded as exchanges of their own.

## Testing it

The SDK runs with no proxy around. `Alternera.Plugin.Test` holds a context
and a way to run a step, `Alternera.Plugin.Test.Contract` checks the
contract, and `Alternera.Plugin.Test.Host` answers what would ask the proxy,
with no setup. An outbound call goes to the function
`Alternera.Plugin.Test.stub_outbound/1` set; nothing leaves the test.

```elixir
defmodule MyPluginTest do
  use ExUnit.Case, async: true
  use Alternera.Plugin.Test.Contract

  plugin_contract MyPlugin,
    settings: [
      %{
        "from" => %{"in" => "request_headers", "name" => "X-User"},
        "to" => %{"in" => "vars", "name" => "user"}
      }
    ]
end
```

## Building it into the proxy

A plugin is built into the proxy, not loaded at run time. In the proxy's
source, add it with the proxy's mix task, from Hex, a git tag or a path:

```bash
mix alternera.plugin add my_plugin --git https://example.com/my_plugin.git --tag v1.0.0
```

It writes the git-ignored `config/plugins.exs`, a plain data file with
the dependencies and the plugin modules (`%{deps: [...], plugins:
[MyPlugin]}`), fetches and compiles the package, finds its plugin modules
and brings its hooks and classes into the asset build. `mix
alternera.plugin list` shows what is built in and the installation
settings each package declares; `remove` takes one out.

With the file present the lock is `plugins.lock`, git-ignored and seeded from
`mix.lock`, so your build changes no tracked file. In a Docker build the file and
the lock are copied in, before `mix deps.get`, and only `packages/` comes with
them: a `path:` dependency has to live under `packages/` there, and a private git
dependency needs build secrets. The dev image builds without plugins.

## Examples

[`example_plugin/`](../example_plugin) is the smallest plugin worth
copying: a step that changes its side's body, a step editor, and tests on the
SDK's kit.

A plugin in another BEAM language is a thin Elixir module for the contract
over the language's compiled code. A Gleam package, for example, exports its
compiled Erlang with `gleam export hex-tarball`, so building the proxy needs
no Gleam compiler.

## What is promised

- **Stable:** the `Alternera.Plugin` behaviour and `t:Alternera.Plugin.context/0`:
  `call/3` and its results, `signature/2`, the `use` options, the schema's roles and
  `Alternera.Plugin.Inputs`, and `leave/3` for a step that holds. Its
  "Compatibility" section says what may change.
- **Provisional:** everything under `Alternera.Plugin.Provisional`, such as
  the tenant's stores (`Store`), pipeline calls (`Calls`), a cache for what a
  plugin compiled (`Cache`), HTTP calls out of the proxy (`Outbound`), host
  names a plugin claims (`Upstream`), named inputs (`Inputs`), what a played
  step saves (`SavedOutput`), a step's settings checked against the flow on
  a save (`Checks`), a step the proxy's response cache looks up
  (`ResponseCache`) and a plugin's panel for the installation's
  administrator (`Admin`, with `Alternera.Plugin.Editor.AdminPanel`). It
  works and Script and Validate are built on it, but a release can change
  it with a line in [CHANGELOG.md](../CHANGELOG.md).
- **Everything else:** possible, and unsupported.
