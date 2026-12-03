# Runtime registration aggregator

`lazdesk.runtime`

Convenience unit imports native platform, JPEG, H264, WebSocket/direct transport, tunnel relay/client and mORMot cryptographic adapter. No public routines of its own. Linking imports can cause initialization and backend registration.

```pascal
uses lazdesk.runtime, lazdesk.core, lazdesk.capture;
```

**Risk:** deliberately not minimal. This pulls mORMot2 and native dependencies even for a synthetic demo. Choose individual packages for a small build. No LCL renderer dependency.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.runtime.pas) · interface ends before line 18.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.platform.native,
  lazdesk.codec.jpeg,
  lazdesk.codec.h264,
  lazdesk.transport.websocket,
  lazdesk.transport.direct,
  lazdesk.tunnel.websocket,
  lazdesk.tunnel.relay,
  lazdesk.security.mormot;
```

<!-- END GENERATED API -->
