# Alternera SDK

[![CI](https://github.com/10e-ab/alternera-sdk/actions/workflows/ci.yml/badge.svg)](https://github.com/10e-ab/alternera-sdk/actions/workflows/ci.yml)

Alternera is an HTTP proxy and API gateway. It records the traffic that
passes through it, and runs each exchange through a *pipeline* of steps that
check, change, mock or answer requests and responses. This repository holds
the contracts for extending it, under the Apache License 2.0:

- A **pipeline plugin** adds a kind of step: an Elixir module that reads
  parts of the exchange and returns what to write back, with an editor for
  its settings if it wants one.
- A **resource package** adds reference data the proxy keeps for each tenant
  and pipelines look up (currencies, units of measure, VAT codes), with a UI
  of its own if it wants one.

The packages depend on nothing of the proxy. A plugin is an ordinary Mix
project, licensed as you choose, and is tested with the kits here, no proxy
needed. It is built into the proxy, not loaded at run time.

## A plugin

A step that upper-cases its side's body, cut down from
[`example_plugin/`](example_plugin):

```elixir
defmodule BodyCase.Plugin do
  use Alternera.Plugin,
    sdk: 1,
    id: "body_case",
    name: "Body case",
    description: "Upper-cases the body.",
    directional: true

  alias Alternera.Plugin.{Inputs, Location}

  # The settings are checked once, when the step is prepared.
  @impl true
  def init(%{"direction" => direction}) when direction in ["request", "response"],
    do: {:ok, %{side: String.to_existing_atom(direction)}}

  def init(_settings), do: {:error, ["direction must be request or response"]}

  # The step reads and writes its side's own body, which puts it in that
  # side's body phase.
  @impl true
  def signature(_settings, derived) do
    own = %{location: own_body(derived.direction), at: []}
    %{derived | reads: derived.reads ++ [own], writes: derived.writes ++ [own]}
  end

  # A step returns the writes it wants; the proxy applies them.
  @impl true
  def call(inputs, opts, _context) do
    own = own_body(opts.side)

    case Inputs.read(inputs, own) do
      {:ok, body} when is_binary(body) -> {:ok, [{own, String.upcase(body)}]}
      {:ok, _other} -> {:skip, "the body is not text"}
      {:error, reason} -> {:error, "body_unreadable", reason}
    end
  end

  # The step editor, a LiveComponent (example_plugin/lib/body_case/editor.ex).
  @impl true
  def editor, do: BodyCase.Editor

  @impl true
  def describe(_settings), do: "Upper-cases the body"

  defp own_body(side),
    do: %{in: Location.own_body(Location.phase_side(side || :request)), path: nil}
end
```

Its tests run the contract's checks against it, with no proxy:

```elixir
defmodule BodyCaseTest do
  use ExUnit.Case, async: true
  use Alternera.Plugin.Test.Contract

  plugin_contract BodyCase.Plugin, settings: [%{"direction" => "response"}]
end
```

## The packages

| Package | What it is |
|---|---|
| [`alternera_plugin_sdk`](alternera_plugin_sdk) | The pipeline plugin contract: the `Alternera.Plugin` behaviour, the step modules under it, `Alternera.Plugin.Host`, and the test kit (`Alternera.Plugin.Test`, `Alternera.Plugin.Test.Contract`). |
| [`alternera_plugin_editor`](alternera_plugin_editor) | The step editor contract, `Alternera.Plugin.Editor`: a plugin's editor is a LiveComponent. Kept apart so that the SDK stays free of LiveView. |
| [`alternera_ui_kit`](alternera_ui_kit) | Alternera's look as function components (`Alternera.UIKit`), used by both UI contracts. |
| [`alternera_resource_sdk`](alternera_resource_sdk) | The resource package contract: `use Alternera.Resource` declares Ash resources of reference data the proxy hosts, with a test kit (`Alternera.Resource.Test`). |
| [`alternera_resource_ui`](alternera_resource_ui) | The contract of a resource package's own UI, `Alternera.Resource.UI`. |

`alternera_plugin_editor` builds on the SDK and the UI kit;
`alternera_resource_ui` on the resource SDK and the UI kit.

## Using them

The packages need Elixir 1.19 or later. They go to Hex with Alternera's
0.9.0 release; until then, fetch them by git at the release tag:

```elixir
defp deps do
  [
    {:alternera_plugin_sdk,
     git: "https://github.com/10e-ab/alternera-sdk.git",
     tag: "v0.9.0",
     subdir: "alternera_plugin_sdk"},
    # Only with a step editor of your own:
    {:alternera_plugin_editor,
     git: "https://github.com/10e-ab/alternera-sdk.git",
     tag: "v0.9.0",
     subdir: "alternera_plugin_editor"}
  ]
end
```

Once they are on Hex, that becomes:

```elixir
{:alternera_plugin_sdk, "~> 0.9.0"},
{:alternera_plugin_editor, "~> 0.9.0"}
```

## Guides

- [Writing a plugin](docs/writing-plugins.md): the callbacks, what a step
  reads and writes, holding the rest of the exchange, streaming a body,
  testing, and building it into the proxy.
- [Writing a resource package](docs/writing-resource-packages.md): the
  domain and its resources, a UI of your own, migrations, testing, and
  building it into the proxy.
- [`example_plugin/`](example_plugin): a plugin to copy, with a step editor
  and its tests.

## Status

The contracts are at 0.x and may still change between minor versions.
`sdk: 1` in `use Alternera.Plugin` is the major version of the contract a
plugin is written against, and the proxy refuses to boot with a plugin
written against another one. The guides' "What is promised" sections say
which parts are stable and which are provisional
(`Alternera.Plugin.Provisional` and the resource UI contract).

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) covers running the packages' tests,
changing a contract together with the proxy, and releasing.

## Licence

Every package here is licensed under the Apache License, Version 2.0
(`LICENSE` and `NOTICE` in each package). Alternera itself, the proxy these
packages plug into, is under the Elastic License 2.0.
