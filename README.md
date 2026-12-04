# Alternera SDK

The contracts an [Alternera](https://github.com/10e-ab/alternera) plugin or
resource package is written against. Each is a Mix project of its own and a
package on Hex; none depends on anything of the proxy, so a plugin lives in a
project of its own and is tested with the kits here, no proxy around.

| Package | What it is |
|---|---|
| [`alternera_plugin_sdk`](alternera_plugin_sdk) | The pipeline plugin contract: the `Alternera.Plugin` behaviour, the step modules under it, `Alternera.Plugin.Host`, and the test kit (`Alternera.Plugin.Test`, `Alternera.Plugin.Test.Contract`). |
| [`alternera_plugin_editor`](alternera_plugin_editor) | The step editor contract, `Alternera.Plugin.Editor`: a plugin's editor is a LiveComponent. Apart from the SDK so that the SDK stays free of LiveView. |
| [`alternera_ui_kit`](alternera_ui_kit) | Alternera's look as function components (`Alternera.UIKit`), under both UI contracts. |
| [`alternera_resource_sdk`](alternera_resource_sdk) | The resource package contract: `use Alternera.Resource` declares Ash resources of reference data the proxy hosts, with a test kit (`Alternera.Resource.Test`). |
| [`alternera_resource_ui`](alternera_resource_ui) | The contract of a resource package's own UI, `Alternera.Resource.UI`. |

`alternera_plugin_editor` builds on the SDK and the UI kit;
`alternera_resource_ui` on the resource SDK and the UI kit.

[`example_plugin/`](example_plugin) is a plugin to copy: a step with a step
editor and its own tests on the SDK's kit.

## Using them

The packages go to Hex with Alternera's 0.9.0 release. Until then this
repository is private, and only those with read access can fetch them, by
git at the release tag (`tag: "v0.9.0", subdir: "<package>"`).

```elixir
{:alternera_plugin_sdk, "~> 0.9.0"},
{:alternera_plugin_editor, "~> 0.9.0"}
```

The guides are in Alternera's repository: `docs/WRITING_PLUGINS.md` for a
pipeline plugin, `docs/WRITING_RESOURCE_PLUGINS.md` for a resource package.

## Working on them

Inside this repository a package names its siblings by path, so they change
together. Each has its own tests:

```bash
cd alternera_plugin_sdk && mix deps.get && mix test
```

The resource packages' tests need a Postgres on localhost (user and password
`postgres`, or `DATABASE_HOST`).

A change to a contract usually goes with a change to the proxy. Alternera
names these packages by release (the `sdk/1` helper in its `mix.exs`), and
takes them from a checkout of this repository instead when
`ALTERNERA_SDK_PATH` holds its absolute path. From Alternera's checkout:

```bash
export ALTERNERA_SDK_PATH="$HOME/projects/10e/alternera-sdk"
```

```bash
mix deps.get && mix test
```

This repository's CI runs only the packages' own tests. The tests that run
plugins through real pipelines, and the rule that the SDK calls nothing of
the proxy (`test/alternera/plugin/sdk_dependencies_test.exs`,
`test/alternera/plugin_contract_test.exs`), are in Alternera's repository: run
its suite against a change here, as above, before tagging a release.

## Releasing

1. Run Alternera's tests against `main` here (above).
2. Bump `@version` in the five `mix.exs` files and tag `v<version>`.
3. In Alternera, change the tag in every `sdk/1` (the root `mix.exs`, each
   package under `packages/`, `examples/my_script`); a test there fails if
   they disagree.

## Publishing

A Hex package can depend only on Hex packages, so a published package names
its siblings by version: `ALTERNERA_SDK_PUBLISH=1` switches the path
dependencies to `~> <version>`. The packages go up in dependency order:

1. `alternera_plugin_sdk`
2. `alternera_ui_kit`
3. `alternera_plugin_editor`, `alternera_resource_sdk`
4. `alternera_resource_ui`

```bash
cd alternera_plugin_sdk && ALTERNERA_SDK_PUBLISH=1 mix hex.publish
```

## Licence

Every package here is licensed under the Apache License, Version 2.0
(`LICENSE` and `NOTICE` in each package). Alternera itself, the proxy these
packages plug into, is under the Elastic License 2.0.
