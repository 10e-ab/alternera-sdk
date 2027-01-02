# Changelog

Every change to a contract in this repository gets a line here, by package.
A change to a `Provisional` module needs a line but no new major (see "What
is promised" in [docs/writing-plugins.md](docs/writing-plugins.md)).

## alternera_resource_sdk 0.10.1 (2027-01-02)

### alternera_resource_sdk

Added:

- `Alternera.Resource.read/2` and `read_one/2`: a read that the host can answer
  from memory while its database is away, and the optional callback
  `Alternera.Resource.Host.read/2` it asks.
- The option `offline_actions` of `alternera_resource`: the read-only actions
  that read only that way, each with the resources it reads
  (`Alternera.Resource.Info.offline_actions/1`, contract rule 11).
- `Alternera.Resource.InMemory`: answers a query from records in memory, for a
  host.
- `Alternera.Resource.Test.Host`: `put_database/1` and `without_database/1`.

## 0.10.10 (2027-01-02)

### alternera_plugin_sdk

Added:

- `Alternera.Plugin.Provisional.Admin`: the optional `admin_panel/0`, by
  which a plugin names a LiveComponent the host shows on its page of
  plugins, for the installation; the types of what such a panel may read
  (`t:holding/0`: the plugin's steps as the pipelines hold them, and
  `t:steps/0`, the host's function that reads them); and
  `panel/1` and `problems/1`, by which a host reads it. A panel that is no
  LiveComponent is logged and not shown.
- `Alternera.Plugin.Test.admin_panel_problems/1`, and the contract kit
  checks a plugin's panel with it.

### alternera_plugin_editor (0.10.4)

Added:

- `Alternera.Plugin.Editor.AdminPanel`: what a panel builds on. `use` it
  for `update/2`, the read-only guard (read only until the host says
  otherwise) and the proxy's look; `props/0` lists what the host gives a
  panel, and `held_steps/1` reads the plugin's steps through the host.

## 0.10.9 (2027-01-02)

### alternera_plugin_sdk

Added:

- `Alternera.Plugin.Provisional.HeapPeak`: a meter also counts its
  process's garbage collections, the full ones among them and their time
  (`finish/1`, `note_collections/1`, `take_collections/0`), and a host says
  that every step is to be metered (`measure/1`, `measuring?/0`).
- The directive `measure_memory` (`Alternera.Plugin.CallAdapter.directive_keys/0`).
- `Alternera.Plugin.Location`: where the host measures, work on a body in a
  process of its own notes its collections for the step.

## 0.10.8 (2027-01-02)

### alternera_plugin_sdk

Added:

- `Alternera.Plugin.JsonPathSeek`: finds, in a JSON body that arrives in
  pieces, where the array a path of object keys names begins, and decodes
  and writes the keys around it, so a step can stream that array.
- `Alternera.Plugin.JsonOmit`: nulls and empty objects and arrays left out
  of a JSON value, as the script steps' `omit_nulls` and `omit_empty` say.

## 0.10.7 (2027-01-01)

### alternera_plugin_sdk

Added:

- `Alternera.Plugin`: the trait option `inline:` and the optional
  `inline?/1` of a plugin, by which a step promises to return in time and
  to leave nothing behind in its process, so the host may run it in the
  connection's own process. `Alternera.Plugin.inline?/2` answers for a
  step; one that raises is logged and promises nothing. Off by default: a
  plugin that says nothing runs as before.
- `Alternera.Plugin.JsonPath.decoding_once/1`: within it `dig/2` reads each
  text as JSON once. `Alternera.Plugin.Variables.resolve/2` uses it, so a
  template that names many paths of one large variable, step output or
  input no longer decodes it for each of them.

Removed:

- `Alternera.Plugin.Provisional.JsonSchema`, and with it the dependencies
  `jsv` and `json_xema`. Nothing else in the SDK called it: it is the
  proxy's own JSON Schema check, used by its Validate steps, and lives
  there now (`Alternera.JsonSchema`, in the proxy's
  `packages/alternera_json_schema`). A plugin that checks a schema names a
  JSON Schema library of its own.
- `Alternera.Plugin.HeaderCatalogue`, which moved to the editor package.
  `alternera_plugin_editor` 0.10.2 and older call it here, so take the new
  editor together with this version.

### alternera_plugin_editor (0.10.3)

Added:

- `Alternera.Plugin.Editor.HeaderCatalogue`: the common headers and their
  typical values, which `HeaderSuggestions` offers. It was
  `Alternera.Plugin.HeaderCatalogue` in the SDK, where only this package
  used it.

## 0.10.6 (2026-12-26)

### alternera_plugin_sdk

Fixed:

- `Alternera.Plugin.JsonPath`: `decode/1` refuses a number literal over
  400 bytes (`max_number_bytes/0`) with a `JSON.DecodeError` at the
  number's offset. The stdlib decoder made a bignum of a literal of any
  length, at about 136 ms of CPU per MiB of digits, and raised past about
  1.26 million digits instead of answering an error, so a client could
  spend the proxy's CPU with a body that is one long number.
- `Alternera.Plugin.JsonIndex`: the validating scan builds no number, and
  a text holding a number over the bound is `:not_json`, as for
  `JsonPath.decode/1`.
- `Alternera.Plugin.ValueType`: `convert/2` to `"json"` and
  `Alternera.Plugin.Provisional.JsonSchema`'s decode of a piece go by the
  same bound.

Added:

- `Alternera.Plugin.JsonPath`: `decode_plain/1`, the decode of
  `JSON.decode/1` (objects as maps) with the errors and the number bound
  of `decode/1`, and `max_number_bytes/0`.

## 0.10.5 (2026-12-20)

### alternera_plugin_sdk

Added:

- `Alternera.Plugin.Variables`: `${key_exchange}` and
  `${upstream_key_exchange}`, the key exchange of the client's and of the
  upstream's connection as a `key_exchange` condition compares it
  (`post_quantum`, `classical`, `tls12` or `none`), read from the
  request's `:key_exchange` and `:upstream_key_exchange`; nothing while it
  is not known, as for the upstream before it is dialed.
  `request_fact/2` reads them; `request_facts/0` does not list them.
- `Alternera.Plugin.Template`: `check/1` accepts them.

### alternera_plugin_editor (0.10.2)

Added:

- `TemplateSuggestions` offers `key_exchange` and `upstream_key_exchange`.

Fixed:

- A published package names each sibling by that sibling's own version
  (also `alternera_resource_ui`): the packages are released apart, and
  naming them by its own version asked for an `alternera_ui_kit` 0.10.2
  that does not exist.

## 0.10.4 (2026-12-19)

### alternera_plugin_sdk

Fixed:

- `Alternera.Plugin.Variables`: `resolve/2` replaces every `${…}`
  placeholder in one pass over the template as written. It used to replace
  them one kind after another, so a value put in early (a request path, a
  path parameter, a variable a step copied from a header, an error's
  message or response, a client's name) was read again by the later
  kinds: a client sending `/${steps.token.body}` to a template holding
  `${path}` got the step's output back. Every value now comes out as it
  is. Text that only looks like a placeholder is left as before. A
  reference built from another (`${steps.${var.which}.body}`), which the
  passes happened to fill, now comes out as text with the inner one
  filled.
- `Alternera.Plugin.Template`: `check/1` refuses a reference built from
  another, so a step that writes one is told when it is saved.
- `Alternera.Plugin.Provisional.JsonSchema`: a draft 4 or 6 schema
  (read by `JsonXema`) refuses a value on which one of its patterns
  backtracks past `JSV`'s budget, with `backtracks too far to check
  against <pattern>` at the text's path. `JsonXema` read such a match as
  no match, so a pattern under `not`, or a `patternProperties` member,
  let a value through that the schema was written to refuse.

## 0.10.3 (2026-12-12)

The registered party that calls through Alternera is a **client** (was
"proxy user"), and the request's sender is the client too (was "caller").
No old name is kept: Alternera must take this release and its own rename
together, and so must a plugin that makes outbound calls or is a message
source. A host that still gives `auth_info` a `:proxy_user_id` is not
refused: its clients read as anonymous, and their reference is their
address.

### alternera_plugin_sdk

Changed (breaking):

- `Alternera.Plugin.Variables`: `${caller.<field>}` is `${client.<field>}`
  and `${caller.key}` is `${client.ref}`; `request_fact(:caller, …)` is
  `request_fact(:client, …)`, its map's `"key"` is `"ref"`;
  `caller_key/2` is `client_ref/2`, and a registered client's reference
  reads `client:<id>` (was `user:<id>`). `auth_info` is read by
  `:client_id` (was `:proxy_user_id`).
- `Alternera.Plugin.Template`: the namespace `caller` is `client`;
  `check/1` answers a `${caller.<field>}` with the `${client.<field>}` it
  meant.
- `Alternera.Plugin.Host`: the callbacks `caller_claims/3` and
  `sign_caller/2` are `client_claims/3` and `sign_client_identity/2`.
- `Alternera.Plugin.Provisional.Identity`: `caller/3` is `client/3`.
- `Alternera.Plugin.Provisional.Outbound`: `as: {:proxy_user, id}` is
  `as: {:client, id}`.
- `Alternera.Plugin.Provisional.Source`: the context's `proxy_user_id` is
  `as_client_id`; `Plugin.Test.source_context/2` gives it.
- `Alternera.Plugin.Test.Host`: `put_caller/1` is `put_client/1`, and the
  stub client identity token starts with `test-token.` (was
  `test-assertion.`).

### alternera_plugin_editor (0.10.1)

Changed (breaking):

- The editor assign `granted_proxy_users` is `granted_clients`.
- `TemplateSuggestions` offers `client.<field>` (with `client.ref`) in
  place of `caller.<field>`.
- The `editing_in` assign is `%{node, participants}` (was `%{node,
  clients}`): who else is in a step's settings is a participant of the
  editing session. An editor passes it on unread.

### alternera_ui_kit (0.10.1)

No change: released so that `alternera_plugin_editor` 0.10.1, which
requires its siblings at its own version, resolves.

## 0.10.2 (2026-12-11)

### alternera_plugin_sdk

Added:

- `installation_schema/0`, an optional callback of `Alternera.Plugin`:
  the shape of the plugin's installation settings (host roots, pools,
  limits, references to secrets), in the schema language step settings
  use. A package that is no plugin declares it on a module with
  `@behaviour Alternera.Plugin.Installation`, named in its application
  environment under `:installation_schema`.
- `Alternera.Plugin.Installation`: `check/3` checks a section (a keyword
  list or a map, atom or string keys at any depth) and gives the values
  as the application environment holds them (atom keys for the fields
  the schema lists) or every error with its path (`path_text/1`,
  `error_text/2`: `hosts[0].pool.max must be a whole number from 1 to
  64`); `schema/1` and `schema_for_app/2` find a package's schema;
  `secret_paths/2` and `mask/2` find and hide secret values;
  `schema_problems/1` checks a schema.
- `secret: true` on a `:string` schema field, or on a `:map` without
  `fields` (each value a credential, the keys in view): never shown or
  logged; `mask/2` covers a list row whose tag names no variant with every
  variant's secrets.
- An installation schema's `:enum` may list atoms; `cast` then also takes
  an atom's name as text (`"http2"` as `:http2`, `"true"` as `true`). A
  step's `settings_schema/0` keeps text values (the contract kit says so).
- A list's variant tag written as an atom (`kind: :http`) names the
  variant of the same text, and comes back as text.
- `check/3` refuses an object that names a key twice, as an atom and as
  text, instead of keeping one.
- The contract kit checks an installation schema
  (`Plugin.Test.installation_problems/1`).

## 0.10.1 (2026-12-08)

### alternera_plugin_sdk

Fixed:

- Lenient `load/1` of a `settings: :cast` plugin skips a row that
  `settings_opts/1` refuses with a `SettingError` keyed inside it, as it
  skips a row the schema refuses: the row is left out (stored indexes
  kept), named in `skipped`, and the hook runs again on the rest, a
  bounded number of times. A hook error outside every row, or a plain
  message, still fails the load. `init/1` stays strict.
- `cast` reads a number stored as text, as the plugins' own `init/1`
  did and as form posts store it: an `:integer` takes a string that is,
  trimmed, an optional sign and digits (`"5"`, `" 404"`, `"-2"`); a
  `:number` also a decimal with digits on both sides of its point
  (`"2.5"`). `range` applies to the number and `values` holds it; `raw`
  and the stored settings keep the text. Other text (`"5s"`, `"1e3"`,
  `".5"`, `""`, and `"5.0"` for an `:integer`) is refused as before.
- `settings_opts/1` answering `{:error, []}` refuses with
  `"settings_opts/1 refused the settings"` instead of no message.

Added:

- `key_pattern` on a `:map` field: each key matches it (a header map's
  names), refused at `[map, key]` with rule `:pattern`.
- A variant's `only:` is enforced by `cast`: a row of that variant on
  settings whose named top-level key (`"direction"`) holds another value
  is refused at its tag, rule `:variant`, `"type query is only for a
  direction of request"`.
  It reads the top level with defaults filled in, and takes atom values
  as their strings. `Settings.schema_problems/3` (so the contract kit)
  refuses an `only` that is not a map of top-level keys to lists of
  strings.

## 0.10.0 (2026-12-07)

### Schema-driven settings (alternera_plugin_sdk, alternera_plugin_editor: minor)

Added, in `alternera_plugin_sdk`:

- `use Alternera.Plugin, settings: :cast`: `use` generates `init/1` and
  `load/1` from `settings_schema/0`, the new optional `settings_rules/0`
  and the plugin's `settings_opts/1` (required with the option). A plugin
  with the option that writes `init/1` or `load/1`, or no
  `settings_opts/1`, does not compile; nor does one whose rules name a
  key its object does not list, whose `pattern` does not compile, or
  whose `default` its own field refuses. `__call__()` holds
  `settings: :cast`.
- `Alternera.Plugin.Settings`: `cast/3`, `cast_schema/3` (a schema with no
  plugin, for a host's container), `init/2`, `load/2` (lenient),
  `errors/2`, `message/2`, `cast?/1`, `drawable?/1`, `schema_problems/3`
  (`directional:` option);
  `rows/2`; the struct `%Settings{values, direction, side, locations,
  targets, raw, skipped, kept_rows}`.
- Lenient `load/1` keeps stored row indexes: it never edits the stored
  settings, but re-casts them with the bad parts left out (`cast/3`'s
  `:skip`). A list in `values` holds only the kept rows, so a plugin that
  names a row by index (a template path such as `["properties", i,
  "value"]`, a `SettingError` key) reads it from `Settings.rows(cast,
  path)` (`[{row, stored_index}]`), never `Enum.with_index/1` over
  `values`. `locations` keys, error keys and `raw` are as stored.
- `Alternera.Plugin.SettingError`: `%SettingError{key, role, rule,
  message}`, `new/3`, `row/2`, `at?/2`.
- Schema keys: types `:number`, `:json`, `:direction`; `default`,
  `min_length`, `max_length`, `pattern`, `trim`, `max_bytes`, `null`,
  `min_items`, `max_items`, `allows`, `kinds`, `additional`, `rules`.
  `Alternera.Plugin.Test.schema_field_problems/1` accepts them.
- A `settings: :cast` plugin without `editor/0` gets
  `Alternera.Plugin.Editor.Default` (named, not depended on: the plugin
  depends on `alternera_plugin_editor`).
- The contract kit's seventeenth test, "casts its settings from its
  schema", and `Alternera.Plugin.Test.cast_problems/2` behind it; it
  passes for a plugin without the option.
- `CallAdapter.load/2` loads a refusing `settings: :cast` plugin through
  `Settings.load/2` after its `on_refusal` check.

Added, in `alternera_plugin_editor`:

- `use Alternera.Plugin.Editor`: `use Phoenix.LiveComponent`, the
  imports, an overridable `update/2`, a read-only guard and
  unknown-event catch-all around the editor's `handle_event/3`, and
  `put_settings/2` and `update_props/2`, imported from the new
  `Alternera.Plugin.Editor.Base` by the `use` only. `Alternera.Plugin.Editor`
  itself gains no public function, so an editor with a bare
  `import Alternera.Plugin.Editor` and a `put_settings/2` of its own
  compiles as before.
- Props `setting_errors` (`[SettingError.t()]`) and `plugin_module`.
- `RowErrors.split_keyed/6`, `RowErrors.at/2`, `RowErrors.field_text/1`,
  `LocationPicker.error_for/4`; `TargetList.list/1` takes
  `setting_errors`. Each falls back to the words in `errors` without
  keyed errors.
- `Alternera.Plugin.Editor.Default`, the editor drawn from the schema,
  with `field/1`, `changed/4`, `handle_field_event/3` and `label/1`.

**Migrating a plugin** (optional; nothing changes without the option):

1. Add `settings: :cast` to `use Alternera.Plugin`.
2. Move what `init/1` checks into the schema: types, `values`, `range`,
   `default`, bounds, `pattern`; a `"direction"` the plugin accepts
   beyond `request`/`response` as a `type: :direction, allows: [...]`
   field; exclusive or paired keys as rules (`settings_rules/0` for the
   top level, `rules:` beside a list item's or a map's `fields`).
3. Rename `init/1` to `settings_opts/1`. Walk any list whose rows you
   name by index with `Settings.rows(cast, ["list"])` (nested:
   `["outer", i, "inner"]` with the stored `i`). It gets `%Settings{}` (values
   with defaults, the direction, parsed locations and To rows) and keeps
   only the checks no schema says, returning `SettingError`s keyed at
   their field (`SettingError.new(["values", 2, "to"], "…")`) or plain
   strings. Delete a hand-written `load/1`.
4. Update the tests that assert `init/1`'s words: the SDK's are uniform,
   `"<field> must be …"`, `"<field> is required"`, `"<field> is not a
   setting"`, behind `"<item_label or list key> N: "` inside a list.
5. Leave `editor/0` out for the default editor, or move the editor to
   `use Alternera.Plugin.Editor` and read `setting_errors`. The host must
   pass `setting_errors` and `plugin_module` for keyed errors and the
   default editor (until it does, `Default` keys the errors itself).

`example_plugin` is migrated, and `docs/writing-plugins.md` shows the new
form ("Settings from the schema", "The step editor").

### alternera_plugin_sdk

Fixed:

- The container form around an outbound call (`CallAdapter.enter_all/2`,
  `leave_all/3`) contains a plugin's fault: a `call/3` that raises, throws
  or exits fails the call `crashed` (500) after the plugins entered before
  it have left with `:not_sent`; a `leave/3` that fails is logged and the
  remaining ones still leave. `leave/3` gets `context.inputs` (an empty
  exchange) there too, as the contract says.
- `use Alternera.Plugin, refuses:` that is not a map of type strings to
  HTTP statuses (100..599) stops the build, instead of crashing at run time.
- `Signature.derive/3` logs a warning, naming the key but never the value,
  for settings that are not a map, settings with atom keys and a location
  that does not parse; To rows that do not parse log one too. Valid
  settings derive as before.
- `Location.read/2` reads a body location built without `path:` as the
  whole body.
- The SDK no longer configures `Alternera.Plugin.Test.Host` as its host.
  Without `config :alternera_plugin_sdk, :host`, `Host.impl/0` falls back to
  the test host only under `mix test`, and raises anywhere else.
- `Plugin.save_warnings/3`, `variable_readers/2`, `variables_changed/2` and
  `CallAdapter.stream_abort/2` contain a throw or exit as they contained a
  raise.
- `Secret.reveal/3` and `reference?/1` take the variable names the proxy
  defines (`[A-Z0-9_]+`) and no others, as the rest of the SDK reads them.
- `Provisional.JsonSchema.validate_doc/3` keeps the sub-schemas it checks
  pieces against under a cache name of their own, so a schema with many of
  them no longer flushes every tenant's compiled schemas.

Added:

- `Provisional.Store` and `Provisional.Files` take the step's context in
  place of the tenant (the preferred form): `Store` reads its
  `store_tenant` (else `tenant_id`) and defaults a write's `dry_run?` from
  the context unless `store_private?`. The tenant-string form is unchanged.
- `Location.schema_field/3` takes `role:` and `required:` options;
  `Location.own_body_at/2` and `Location.variable/2` build a step's own body
  and a variable location.
- `Signature.derive/3` walks a `:map` field's `fields:`.
- `Alternera.Plugin.Test.mistyped_settings/1`; the contract kit's garbage
  sample is built from the plugin's own schema, and a plugin must refuse it
  with messages or accept it, never raise.

Documented:

- `c:Alternera.Plugin.call/3`'s typespec names the `{:ok, inputs}` results
  and the `calls`, `record` and `carry` extras (`t:call_extra/0`);
  `t:context/0` names `owner`, `per_call?`, `inputs`, `reveal_keys`,
  `call_pipeline`, `test_run?` and `recorded_refusal`; `t:schema_field/0`
  names `fields`, `secrecy`, `label_suffix`, `item_label` and
  `template_label`.
- `templates/1` and `exchange_templates/1` are derived by `use`, never
  defined by a plugin.
- `Provisional.Calls.finish/2` is the adapter's: a plugin returns its handle
  as `calls` in its result's extra.
- Moduledocs cite this changelog instead of a design document that is not in
  this repository.

### alternera_resource_sdk

- The contract kit fails a package migration that creates a function
  outside the package's own schema (an unqualified
  `CREATE OR REPLACE FUNCTION ash_*` would replace the host's), and one whose
  module, under the shared `Alternera.Resource.Repo.Migrations`, does not
  start with the package id. Packages must delete Ash's function statements
  from the extensions migration `ash.codegen` writes and start migration
  names with the package id (docs/writing-resource-packages.md,
  "Migrations").
- `Alternera.Resource.Test.start_database!/2` installs Ash's functions in
  the test database itself, as the host does in its own.

### alternera_ui_kit

- The docs no longer promise a `chart/1`, which the kit does not have.

### alternera_resource_ui

- The moduledoc points to `docs/writing-resource-packages.md`.

### Guides

- `docs/writing-plugins.md`: four optional files (with `migration_guides:`),
  the twelve trait options, `sdk:` (defaults, but a plugin outside the proxy
  must name it), `directional:`, `editor/0` as required, `call/3`'s extras,
  and the new `Location` helpers.
- `docs/design/schema-driven-settings.md`: a proposal, not built.
