# body_case: an example plugin

The smallest Alternera pipeline plugin worth copying: a step that turns its
side's body to upper or lower case, with a step editor and its own tests.

- `lib/body_case/plugin.ex`: `use Alternera.Plugin`, `init/1` checking the
  settings, `signature/2` saying what the step reads and writes, `call/3`
  doing the work, `describe/1` and `editor/0`.
- `lib/body_case/editor.ex`: the step editor, a LiveComponent.
- `test/body_case_test.exs`: the contract's checks
  (`use Alternera.Plugin.Test.Contract`) and the step run with the SDK's kit
  (`Alternera.Plugin.Test`), no proxy needed.

```bash
mix deps.get && mix test
```

It names the SDK by path because it sits in the SDK's repository; a project
of your own names it by version (see `mix.exs`). To build a plugin into
Alternera, list it in the proxy's `config/plugins.exs`;
`docs/WRITING_PLUGINS.md` in Alternera's repository is the guide.
