# Contributing

## Running the tests

Each package and the example is a Mix project of its own, with its own
tests. Inside this repository a package names its siblings by path, so they
change together.

```bash
cd alternera_plugin_sdk && mix deps.get && mix test
```

The resource packages' tests need a Postgres on localhost (user and password
`postgres`, or `DATABASE_HOST`). CI also checks formatting, compiles with
warnings as errors, runs Sobelow and builds each package for Hex.

## Changing a contract with the proxy

A change to a contract usually goes with a change to Alternera. Alternera
names these packages by release (the `sdk/1` helper in its `mix.exs`), and
takes them from a checkout of this repository instead when
`ALTERNERA_SDK_PATH` holds its absolute path. From Alternera's checkout:

```bash
export ALTERNERA_SDK_PATH=/path/to/alternera-sdk
```

```bash
mix deps.get && mix test
```

This repository's CI runs only the packages' own tests. The tests that run
plugins through real pipelines, and the rule that the SDK calls nothing of
the proxy (`test/alternera/plugin/sdk_dependencies_test.exs`,
`test/alternera/plugin_contract_test.exs`), are in Alternera's repository:
run its suite against a change here, as above, before tagging a release.

The guides in `docs/` describe the contract: a change to it updates them in
the same commit, and adds a line to `CHANGELOG.md`.

## Releasing

1. Run Alternera's tests against `main` here (above).
2. Bump `@version` in the `mix.exs` of each package that changed (patch
   only), retitle `CHANGELOG.md`'s "Unreleased" section with the version,
   tag `v<version>` (the plugin SDK's version), and publish the changed
   packages to Hex (below).
3. In Alternera, change the requirement in every `sdk/1` (the root
   `mix.exs`, each package under `packages/`, `examples/my_script`); a test
   there fails if the copies disagree.

## Publishing

A Hex package can depend only on Hex packages, so a published package names
its siblings by version: `ALTERNERA_SDK_PUBLISH=1` switches the path
dependencies to `~> <version>`, each sibling's own `@version`, so publish
a sibling before a package that needs its new version. The packages go up in dependency order:

1. `alternera_plugin_sdk`
2. `alternera_ui_kit`
3. `alternera_plugin_editor`, `alternera_resource_sdk`
4. `alternera_resource_ui`

```bash
cd alternera_plugin_sdk && ALTERNERA_SDK_PUBLISH=1 mix hex.publish
```
