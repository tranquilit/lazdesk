# Full library aggregator

`lazdesk.full`

Imports `lazdesk.runtime` and `lazdesk.renderer.lcl`. No public routines of its own. Convenience dependency for full GUI programs.

```pascal
uses Interfaces, Forms, lazdesk.full, lazdesk.core;
```

**Risk:** includes LCL and runtime/native/mORMot dependencies. For console tools or headless core, select explicit units instead. See [installation](../start/install.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.full.pas) · interface ends before line 12.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.runtime,
  lazdesk.renderer.lcl;
```

<!-- END GENERATED API -->
