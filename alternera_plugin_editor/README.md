# alternera_plugin_editor

What an [Alternera](https://github.com/10e-ab/alternera) plugin's step
editor builds on: `Alternera.Plugin.Editor`, which holds the way back to the
pipeline editor, the props every step editor gets and `<.icon>`. It is apart
from `alternera_plugin_sdk` so that the runtime SDK stays free of LiveView; a
plugin that brings a step editor depends on both.

    {:alternera_plugin_sdk, "~> 0.9.0"},
    {:alternera_plugin_editor, "~> 0.9.0"}

A step editor is a LiveComponent, and the plugin's `editor/0` returns its
module. The proxy's `mix alternera.plugin_assets` adds a plugin package's
`lib` to Tailwind's sources and bundles its colocated hooks, so a utility
class or a `hero-*` icon named in a package is generated like one named in
the proxy.

The tests live in Alternera's repository:
`test/alternera/plugin/sdk_dependencies_test.exs` holds the rule that this
package calls nothing of the proxy, and
`test/alternera_web/live/pipelines_live/plugin_editor_test.exs` keeps the
props equal to what the pipeline editor passes.

## Licence

Licensed under the Apache License, Version 2.0 (`LICENSE`, `NOTICE`).
Alternera itself, the proxy this package plugs into, is under the Elastic
License 2.0.
