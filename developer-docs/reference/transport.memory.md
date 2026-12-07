# In-process memory transport

`lazdesk.transport.memory`

`CreateMemoryPair(out A,B,Capacity=16)` creates connected opposite endpoints. Each endpoint sends into the other endpoint's bounded mailbox; both advertise `csLocalMemory`. Capacity follows mailbox bounds. Close invalidates the pair and discards queued messages. No sockets, TLS or dependencies outside Core.

```pascal
CreateMemoryPair(A, B, 16);
Require(A.Send('hello'), 'send');
Require(B.Receive(Data), 'receive');
A.Close;
```

Use [tutorial_session](../guides/full-session.md) to test complete sessions, permissions, codecs and input without network. **Risk:** memory transport does not simulate real network latency, TLS verification or network backpressure distribution.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.memory.pas) · interface ends before line 14.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.transport;

/// Create two connected in-memory message transports for portable tests and local sessions.
procedure CreateMemoryPair(out A, B: ILdTransport; Capacity: Integer = 16);
```

<!-- END GENERATED API -->
