# Schema-driven settings: validation and a default step editor

Status: steps 1 and 2 of "Order" built, 2026-12-07 (`alternera_plugin_sdk`
and `alternera_plugin_editor`, unreleased minor). This document says what
was built; "Decisions" at the end records how the open questions were
settled.

## The problem

A plugin declares its settings twice: once as data in `settings_schema/0`
(for the generated reference, the Configuration step's field list, the
signature's roles) and once as code in `init/1`, which is the only thing
that refuses bad settings. Nothing checks the two against each other, so
they drift. In the three shipped plugins read for this proposal:

| Plugin | What the schema says | What `init/1` does |
| --- | --- | --- |
| Validate | `direction` is an enum of `request`, `response` | also accepts `answer` (as the request, with answer access) |
| Validate | `schema` is `required: true` | not required when `schemas` is given; `schema` and `schemas` exclude each other; `schemas` is response only |
| Validate | `on_invalid` enum, no default | `nil` means `fail` (a default the schema cannot say) |
| Set | `value`, `default` are `type: :string` | any JSON value; null refused; at most 64 KiB encoded |
| Set | `values` is a list, no bounds | at most 64 rows; a row takes `from` or `value`, not both; `default` only with `from` |
| Throttle | no `settings_schema/0` at all (`[]`) | `Gate.setting_keys/0`, `@limits`, `@defaults` and `rule_errors/1` hold the whole contract |

Each `init/1` repeats, by hand: unknown keys, enum membership, booleans,
integer ranges, direction (including `answer`), required keys and the
error wording for each. That is 40 to 60 percent of a small plugin
(Throttle's `init/1` and `Gate.setting_errors/1`; Set's `known_keys`,
`direction`, `row_keys`; Validate's `known_keys`, `direction`,
`on_invalid`). The editors then repeat it a third time: Throttle's editor
re-runs `Gate.setting_errors/1` and maps messages back to fields by
label, and Set's editor guesses which picker an error belongs to by
searching the message text (`error_place/2`: "cannot read", "write only",
"nowhere to write"), as does `LocationPicker.role_of_error/1` by message
prefix ("Transform source:", "Request: target:").

## Goals

1. One declaration: `settings_schema/0` is the source of truth for the
   checks it can express, and the SDK runs them.
2. `init/1` keeps only what the schema cannot say, and gets settings that
   already passed the schema, with defaults filled.
3. Errors carry where they are (key path, row, role), so an editor puts
   them at their field without reading the text.
4. A plugin whose settings are flat fields gets a working editor without
   writing one.
5. Additive: no callback, option or result shape is removed or renamed;
   a plugin that ignores all of this behaves as today.

Non-goals: replacing JSON Schema validation of bodies; a generic form
builder for every editor in the proxy; changing stored settings.

## 1. What the schema lacks

`t:Alternera.Plugin.schema_field/0` today has `key`, `type` (`:enum`,
`:integer`, `:string`, `:boolean`, `:map`, `:list`), `required`, `values`,
`aliases`, `range`, `item`, `role`, `label`, `configurable`,
`configurable_on`, `skips*`, `reveal`, `json_schema`, `api_definition`
and the template labels. Additions, all optional keys of the same map:

- **`default`** — the value an absent key means. Filled by `cast` before
  `init/1`; shown as the editor's placeholder; printed in the reference.
  Throttle's `max_wait_ms => 10_000`, Validate's `on_invalid => "fail"`.
  A default is never written into stored settings (the editors' rule that
  an untouched field stays absent holds).
- **String constraints** — `min_length`, `max_length` (bytes, as the
  plugins count them today), `pattern` (a regex source string, so the
  schema stays plain data), `trim: true` (what `put_text/3` does in the
  editor, applied on read). Throttle's `name` is "1 to 100 characters".
- **`:number`** beside `:integer`, with `range` as today.
- **`:json`** — any JSON value (Set's `value` and `default`), with
  `max_bytes` (encoded size) and `null: false`. Today these are mistyped
  `:string`.
- **Object `fields`** — `type: :map, fields: [schema_field]` for an object
  of known keys (Request's `retry`, a To row). `Signature.derive/3` walks
  them already (added with this work); `cast` checks them as it checks the
  top level, and `additional: false` (default) refuses unknown keys in
  them. `type: :map` without `fields` stays "an object of names to
  values".
- **List bounds** — `min_items`, `max_items` on `:list` (Set's 64 rows).
- **`direction` as a field kind** — `type: :direction, allows: [:request,
  :response, :answer]` instead of an `:enum` of strings. `cast` reads it
  with `Location.direction/1` (aliases included) and yields the atom; the
  `answer` case stops being a hand-written clause in each plugin. A
  `directional: true` plugin that lists no such field gets
  `[:request, :response]` by default.
- **Location kinds** — on `role: :location` / `:target` fields,
  `kinds: [...]` (the `in` values allowed) and `access` derived from the
  direction (`Location.allowed/3`). `cast` parses the location
  (`Location.parse/1`) and checks `allowed`; the result holds the parsed
  location, so `init/1` stops calling `Location.parse/1` itself.
- **Cross-field rules** — a short declarative list, for the common
  shapes only. A rule names keys of one object: the top level's go in
  the optional callback `settings_rules/0` (default `[]`), an object's or
  a list row's in `rules:` beside its `fields` (on a `:map`, on a list's
  `item`, on a variant), so a rule never needs a path:

  ```elixir
  def settings_rules do
    [
      {:one_of, ["schema", "schemas"]},          # exactly one
      {:together, ["calls", "per_ms"]},           # both or neither
      {:at_least_one, [["calls", "per_ms"], "max_concurrent"]},
      {:only_when, "schemas", direction: [:response]}
    ]
  end

  %{key: "values", type: :list, item: %{
      fields: [...],
      rules: [{:one_of, ["from", "value"]}, {:requires, "default", "from"}]  # each row
    }}
  ```

  A key is set for a rule when it holds a value that is not empty (nil,
  `""`, `[]`, `%{}`) or has a default; a value its own field refuses
  still counts as set, so it gets that one error and no rule's. Anything
  beyond these shapes goes in `settings_opts/1` (below). Rules are data,
  so the reference can print them. A rule naming a key its object does
  not list stops the build.

## 2. `cast`: the function and how `init/1` uses it

```elixir
@spec Alternera.Plugin.Settings.cast(module(), map(), keyword()) ::
        {:ok, Alternera.Plugin.Settings.t()} | {:error, [Alternera.Plugin.SettingError.t()]}
```

`Settings.cast(MyPlugin, settings)` checks `settings` against
`MyPlugin.settings_schema/0` and `settings_rules/0`, and answers:

```elixir
%Alternera.Plugin.Settings{
  values: %{"calls" => 10, "per_ms" => 5000, "max_wait_ms" => 10_000, ...}, # defaults filled
  direction: :request,           # :request, :response or :answer; nil when not directional
  side: :request,                # Location.phase_side(direction)
  locations: %{["to"] => %{in: :vars, ...}, ["values", 0, "from"] => ...},  # parsed, by path
  targets: [row],                # Plugin.Targets.parse/4's rows when there is a To list
  raw: settings                   # as stored
}
```

It checks, in order, and collects every error rather than stopping at the
first (today `with` chains stop at the first, so a user fixes one thing
per save): settings are a map with string keys; no unknown keys (at every
level that has `fields`); required keys present (after defaults); each
value's type, enum (with `aliases`), range, string and list bounds;
locations parse and are allowed for the direction; then the rules. Keys
the model owns (`on_refusal`, the `configurable: :only` ones) are handled
where they are today (`CallAdapter.init/2`), not by `cast`. A directional
plugin's `"direction"` is an implicit `:direction` field (`allows:
[:request, :response]`) unless the schema lists one; `"target"` is known
beside a To list. A required field a Configuration step may fill is not
required by `cast` (the runner fails the step `not_configured`), and an
empty value on such a field is absent. A `pattern` is compiled once per
pattern (kept in `:persistent_term`), not per cast. A field with
`api_definition` takes the stored name or the definition the host puts in
its place.

How a plugin uses it. Opt in with one option, so nothing changes for a
plugin that does not:

```elixir
use Alternera.Plugin, id: "throttle", ..., settings: :cast
```

With `settings: :cast`, `use` generates `init/1`:

```elixir
def init(settings), do: Alternera.Plugin.Settings.init(__MODULE__, settings)
# cast/3, then settings_opts/1; every error rendered by Settings.message/2
```

and `load/1` (`Settings.load/2`, below). A plugin that writes `init/1` or
`load/1` itself, or no `settings_opts/1`, does not compile; a plugin that
defines `settings_opts/1` without the option gets a warning.

and the plugin writes `settings_opts/1` (a new optional callback, required
when `settings: :cast`):

```elixir
@callback settings_opts(Alternera.Plugin.Settings.t()) ::
            {:ok, opts()} | {:error, [String.t() | Alternera.Plugin.SettingError.t()]}
```

It gets settings that passed the schema and returns the prepared opts, or
the errors only it can find. `init/1`'s contract (`{:ok, opts} | {:error,
[String.t()]}`) is unchanged: structured errors are turned into strings at
that boundary, in today's wording ("Set value 2: …", `Plugin.RowError`),
so the proxy, the contract kit and every caller of `init/1` keep working.
A plugin that wants to keep `init/1` by hand (no option) can still call
`Settings.cast/3` at its top.

**`load/1`.** `load/1` prepares stored settings, which may predate a
check, so `Settings.load/2` is lenient: it drops a key the schema no
longer lists, an optional top-level value that no longer passes its
field, and a list row with anything wrong in it, a field it lacks or a
broken row rule included (the other rows stay; a To list stored as one
`"target"` loses it), re-casts, and names each in `skipped`
(`"skipped: Set value 2: …"`). It never edits the stored settings: each
round re-casts them as stored with the skipped paths left out (`:skip`),
so a kept row keeps its stored index in `locations`, in error keys, in
the step's template paths and in `Settings.rows/2`, which a plugin uses
to walk a list whose rows it names by index (`values` holds only the kept
rows; `kept_rows` maps them to their stored indexes, `skipped` lists the
paths left out, `raw` is as stored). Renumbering the kept rows would point
a row's templates at another row's stored path. It still refuses settings that are not an
object, a wrong or missing direction, a missing required top-level field,
a broken top-level rule, and whatever `settings_opts/1` refuses outside
a row. An error `settings_opts/1` keys inside a list row skips that row
too (0.10.1): the hook's checks are the ones the schema cannot say, and a
plugin that checked rows in `init/1` used to skip them in its `load/1`;
the hook then runs again on the rest, a bounded number of rounds. The two
schema gaps that pushed row checks into the hook are closed: `key_pattern`
on a `:map` checks its keys, and a variant's `only:` is enforced (against
the top level with defaults filled in; `schema_problems/3` refuses an
`only` of another shape). For a `refuses:` plugin, whose
`load/1` the call adapter generates, `CallAdapter.load/2` checks
`on_refusal` and the configuration-only keys as `init/2` does and loads
the rest with `Settings.load/2`; `cast` itself ignores `on_refusal`.

Numbers stored as text (0.10.1). The plugins' own `init/1` read a
trimmed digit string as its number (Rate limit's `requests`,
`per_seconds`, `burst`, Pass client identity's `lifetime_seconds`, Fail's
`status`), and form posts store numbers as strings, so real settings hold
`"5"` and `" 404"`. `cast` reads them the same way: an `:integer` takes
an optional sign and digits, nothing else (not `"5s"`, `"5.0"`, `""`); a
`:number` also takes a decimal with digits on both sides of its point
(`"2.5"` reads as 2.5, `"2"` as 2), and no exponent or bare point. The
`:number` choice keeps one rule for both (what a person types in a form
field, no notation a form would not produce) without widening what an
`:integer` takes. `range` applies to the number, `values` holds it, and
`raw` and what is stored stay as they are. `""` stays absent where a
Configuration step may fill the field, as for any type.

The structured errors also come out separately for the editor (below),
through `Alternera.Plugin.Settings.errors(module, settings)`, which runs
`cast` and the hook and returns the structs. The host's save path calls
it where it now calls `CallAdapter.init/2` and gets both forms.

## 3. Structured errors

```elixir
defmodule Alternera.Plugin.SettingError do
  @type t :: %__MODULE__{
          key: [String.t() | non_neg_integer()],  # path: ["values", 1, "from"]
          role: :location | :target | :template | nil,  # the field's role
          rule: atom() | nil,                      # :required, :enum, :range, :one_of, ...
          message: String.t()                      # the words, without the place
        }
end
```

There is no `row` field: `SettingError.row(error, list_key)` reads it from
`key`. `Settings.message/2` renders today's text (`"Set value 2: the from cannot read
the response body"`, with the item label from the schema's `item_label`),
so string consumers see no change. A plugin's hook may return strings;
they become `%SettingError{key: [], message: text}` (placed in the step's
error box, as now).

What this replaces in `alternera_plugin_editor`:

- `LocationPicker.role_of_error/1` and `shown_error/1`, which read a
  message's prefix ("Transform source:", "Request: target:") to find the
  picker it belongs to, become `LocationPicker.error_for(errors, path)`
  matching `key`. The prefix matching stays as the fallback for strings
  from plugins not yet migrated.
- `RowErrors.split/4`, which parses "Set value N:" out of the text through
  `Plugin.RowError`, gets `RowErrors.split_keyed/6`, a group-by on the
  row in `key`; `RowErrors.at/2` finds a field's error.
- Set's `error_place/2` (searching for "cannot read", "write only",
  "nowhere to write") becomes `error.role` / the last segment of `key`.
- Throttle's `labelled/1` (message to field label) becomes the field's
  label from the schema.

The props gain `setting_errors` (the structs) beside `errors` (the
strings); an editor reads whichever it understands. They also gain
`plugin_module`, the plugin's module, which the default editor reads the
schema and `outputs/0` from.

## 4. A default editor and `use Alternera.Plugin.Editor`

Two pieces, usable separately.

**The base.** `use Alternera.Plugin.Editor` in a LiveComponent brings what
every shipped editor writes by hand:

- `update/2`: assigns the props, `assign_new` for `read_only` (false),
  `errors` and `setting_errors` (`[]`), `shared_names`, and keeps `prefix`
  across updates (Throttle's, Validate's and Set's are the same ten lines);
  overridable.
- the read-only guard: a `handle_event/3` clause, injected first, that
  refuses every event while `read_only` and logs it (each editor's first
  clause today);
- `put_settings(socket, settings)`: no-op when unchanged, else
  `notify_step_settings_changed/2` and assign (Throttle's `changed/3`);
- the catch-all: an event no clause of the editor takes is logged and
  ignored. Both are one wrapper `@before_compile` puts around the
  editor's own `handle_event/3` (`defoverridable` and `super`), so the
  editor's clauses stay together.

**The default editor.** `Alternera.Plugin.Editor.Default`, a LiveComponent
a plugin names in `editor/0` (`def editor, do: Alternera.Plugin.Editor.Default`),
draws the schema's top-level fields. A `settings: :cast` plugin that
defines no `editor/0` gets it: `use` generates `editor/0` returning the
module's name, an atom, so `alternera_plugin_sdk` does not depend on
`alternera_plugin_editor`; the plugin (or the host) does, as for any
editor. After compiling, the SDK checks the schema with
`Settings.drawable?/1` and stops the build when a field cannot be drawn.
There is no `{:builtin, :schema}` id.

| Field | Control |
| --- | --- |
| `:enum` | select, or a segmented control for at most 3 values; the default value leaves the key out |
| `:boolean` | toggle |
| `:integer` / `:number` | number input with `range` as min/max, default as placeholder, kept as typed when not a number (`put_number/3`) so the save names it |
| `:string` | text input, `put_text/3`; `max_length` as `maxlength` |
| `:direction` | nothing: the section gives it |
| `role: :location` keyed `"source"` / `role: :target` keyed `"target"` | `LocationPicker` with `kinds` (the picker's roles are those two keys) |
| `role: :targets` | `TargetList` of the plugin's `outputs/0` |
| `role: :template` | text input |
| `:map` with `fields` | a fieldset of the same controls |
| `:json`, `:list`, `:map` without `fields`, `json_schema` | not drawn: a plugin with one of these writes its own editor (or the section below) |

Labels come from `label` (else the key, humanised), help text from
`description`, errors from `setting_errors` by `key` (without any while
`errors` holds a refusal, from `Settings.errors/2` over the settings).
`on_refusal` is not drawn yet: a `refuses:` plugin writes its editor.

A plugin that needs one custom control keeps the default for the rest:
the default editor's field renderer is a public function component
(`Alternera.Plugin.Editor.Default.field/1`), so a custom editor that uses
the base can draw its own control for one key and `field/1` for the others.

## 5. What stays hand-written

- Rules that are not shapes: Validate's status keys (`200`, `4XX`,
  `default`, unique), its schema size and that a schema compiles
  (`JsonSchema.check/1`); Set's phase rule (a body row forbids writing the
  query or status); Set's "a header goes to a whole variable"; Request's URL
  and method rules. These go in `settings_opts/1`, returning
  `SettingError`s with a `key` so they land at their field.
- Turning settings into prepared opts (atoms, compiled things): the hook's
  job, as `init/1`'s is today.
- Editors for lists of rich rows, JSON Schema text with drafts and
  version pickers (Validate), code (Script), anything visual. They adopt
  the base and `setting_errors`, not the default editor.
- `describe/1`, `signature/2`, `raises/1`: unchanged.

## 6. Migrating the shipped plugins

Each migration is one package change, with no stored settings changed; the
package's existing tests (which check `init/1`'s strings) are the guard
that the wording held. A contract-kit test is added that every
`settings_schema/0` field round-trips through `cast` (a sample built from
the schema passes; one with each constraint broken is refused at that
key).

### Throttle (largest gain)

Today: no schema; `Gate` holds keys, limits, defaults and rules;
`init/1` 23 lines; the editor re-derives fields from `Gate`.

After:

```elixir
use Alternera.Plugin, id: "throttle", ..., refuses: %{"throttled" => 429}, settings: :cast

def settings_schema do
  [
    %{key: "name", type: :string, required: false, min_length: 1, max_length: 100,
      trim: true, label: "Name", description: "..."},
    %{key: "calls", type: :integer, required: false, range: {1, 10_000}, label: "Calls"},
    %{key: "per_ms", type: :integer, required: false, range: {1, 3_600_000}, label: "Period (ms)"},
    %{key: "max_concurrent", type: :integer, required: false, range: {1, 10_000}, label: "Max at a time"},
    %{key: "max_wait_ms", type: :integer, required: false, range: {0, 300_000},
      default: 10_000, label: "Max wait (ms)"}
  ]
end

def settings_rules,
  do: [{:together, ["calls", "per_ms"]}, {:at_least_one, [["calls", "per_ms"], "max_concurrent"]}]

def settings_opts(%{values: values}),
  do: {:ok, %{kind: :throttle, name: values["name"], settings: Gate.settings(values)}}
```

`Gate.setting_errors/1` stays for the Throttle *container* (stored in the
pipeline, not a step) but is rewritten as `Settings.cast` against the same
schema, so the container and the step cannot drift. The editor becomes the
default editor plus the shared-name suggestions on Name (a custom control
for one key, `field/1` for the rest): roughly 300 lines to 80. The
generated reference gains the Throttle step's settings, which it lacks
today.

### Validate

Schema changes: `direction` becomes `type: :direction, allows: [:request,
:response, :answer]` (fixing the drift); `schema` becomes `required:
false` with `{:one_of, ["schema", "schemas"]}` and
`{:only_when, "schemas", direction: [:response]}`; `on_invalid` gets
`default: "fail"`. `init/1`'s `known_keys`, `direction`, `on_invalid` and
the `schema`/`schemas` exclusivity go (about 40 of its 60 lines).
`settings_opts/1` keeps the status keys, sizes and compiling, returning
errors keyed `["schemas", "4XX"]`. The editor keeps its own controls
(schema text, by-status rows, versions) and adopts the base and
`setting_errors`; the To list's errors arrive keyed instead of through
`RowErrors.split/4`.

### Set

Schema changes: `values` gets `max_items: 64`; its row `fields` declare
`to` (`role: :target`), `from` (`role: :location`), `value` and `default`
as `type: :json, max_bytes: 65_536, null: false`; row rules on its
`item`: `{:one_of, ["from", "value"]}` and `{:requires, "default", "from"}`.
`init/1` loses `known_keys`, `direction`, `row_keys`, `to/2`, the
parse-and-allow half of `source/2`, `literal/2`'s checks and the row
count (about 90 lines). `settings_opts/1` keeps the template-at-path
wiring, the "whole variable for a header" rule and the phase rule, each
returning a `SettingError` keyed at its row and field. The editor's
`error_place/2` and its use of `RowErrors.split/4` go; it reads
`setting_errors` by `key`.

### Order

1. SDK: `Settings.cast/3`, `SettingError`, the schema additions,
   `settings_rules/0`, `settings_opts/1`, `settings: :cast`; the contract
   kit's round-trip test. (alternera_plugin_sdk, minor.)
2. Editor: the base, `setting_errors` prop, keyed lookup in
   `LocationPicker`/`RowErrors` with the text fallback; then the default
   editor. (alternera_plugin_editor, minor.)
3. Proxy: the save path passes `setting_errors` (`Settings.errors/2`) and
   `plugin_module`; the reference prints defaults and rules.
4. Throttle, then Validate, then Set; then the other packages as they are
   touched.

## Decisions

- No warning-only `cast` for plugins that have not opted in.
- `settings: :cast` is an explicit `use` option; a plugin with it and no
  `settings_opts/1` does not compile.
- The SDK's uniform wording, no per-field `messages:` overrides: a
  message is the field's name and a predicate (`"calls must be a whole
  number from 1 to 100"`), behind the row's label inside a list (`"Set
  value 2: value and default cannot be set together"`). Packages update
  their tests once.
- The contract kit checks a `settings: :cast` plugin's schema
  (`Settings.schema_problems/2`: rules name real keys, patterns compile,
  defaults pass their field) and round-trips it from the first contract
  settings that cast: an unknown key is refused at its key, each
  required field without a default that only the step sets is refused at
  its key when deleted, each field of a type `cast` checks is refused at
  or under its key when mistyped.
