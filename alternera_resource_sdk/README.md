# alternera_resource_sdk

The resource package SDK of Alternera:
`use Alternera.Resource` declares an Ash resource of reference data the
proxy hosts, and the proxy builds its UI, REST API, MCP tools and pipeline
lookups from that definition. It depends on nothing of the proxy; what it
needs comes through `Alternera.Resource.Host`.

    {:alternera_resource_sdk, "~> 0.10.0"}

`Alternera.Resource.Test` is the kit a package's own tests run on, against a
Postgres of their own.
[Writing a resource package](https://github.com/10e-ab/alternera-sdk/blob/main/docs/writing-resource-packages.md) is the
guide.

## Licence

Licensed under the Apache License, Version 2.0 (`LICENSE`, `NOTICE`).
Alternera itself, the proxy this package plugs into, is under the Elastic
License 2.0.
