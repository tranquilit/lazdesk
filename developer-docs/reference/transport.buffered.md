# Optional buffered transport

`BufferConnection` wraps a connection in a single exclusive I/O worker with separate bounded incoming and outgoing mailboxes. Use it only with an adapter whose methods may safely execute on that worker. It is not automatically enabled for mORMot OpenDirect. The current regression scenario uses the in-memory transport.

A successful `Send` indicates admission into the outgoing queue, not delivery to the peer. `lsFull` signals pressure; `lsClosed` signals shutdown. Limits apply to queued data; a message being processed, native library buffers and socket buffers are outside those counters. Optionally pass a shared `ILdQueueBudget` to cap aggregate mailbox payloads.

Closing discards queued messages. An already committed/in-flight send cannot be recalled. The worker must exit before its connection can be destroyed; a blocking underlying adapter may still delay shutdown. Do not use this wrapper as a way to relax revocation checks. Native transport ownership, fragment cancellation and slow-peer isolation still require platform testing.

`OwnConnectionAttempt(Connection)` retains an owning connection; if its transport implements `ILdPendingConnection`, it polls readiness via that contract. It does not create another worker. A successful `TakeConnection` transfers ownership and releases the pending interface. Do not close the original reference after transfer. Cancelled or failed attempts cannot be reused.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.buffered.pas) · interface ends before line 48.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.transport;

type
  /// Factory and all native I/O execute on the SAME worker. The stop mailbox
  // is a cancellation signal; the factory must check Open during rendezvous.
  ILdConnectionOpener = interface
    ['{D69D0193-0CBB-4BCE-956B-3C6011A641F1}']
    /// Establish an owned connection on the worker thread, observing the supplied stop mailbox.
    function Open(const Stop: ILdMailbox; out Connection: ILdConnection): TLdStatus;
  end;

  /// Optional connection-establishment state exposed by buffered connections.
  ILdPendingConnection = interface
    ['{D69D0193-0CBB-4BCE-956B-3C6011A641F2}']
    /// Report whether the underlying connection is still being established.
    function Pending: Boolean;
    /// Return the connection establishment or transport failure diagnostic.
    function LastError: string;
  end;

/// Optional I/O isolation for transports whose complete connection can be
// transferred to a different owner thread. Never use the original connection
// after wrapping. No session or desktop APIs run on this thread. Close drops
// all queued messages; a native send already in progress cannot be recalled.
// This adapter is experimental for native network integrations: validate the
// adapter's thread affinity, security and shutdown behaviour first.
function BufferConnection(const Connection: ILdConnection; MaxItems: Integer = 64;
  MaxBytes: Integer = 8 * 1024 * 1024; const Budget: ILdQueueBudget = nil): ILdConnection;

/// The returned connection is not Connected until the opener succeeds.
// Supports(Transport, ILdPendingConnection, ...) exposes handshake progress.
function StartBufferedConnection(const Opener: ILdConnectionOpener;
  MaxMessage: Integer; MaxItems: Integer = 64; MaxBytes: Integer = 8 * 1024 * 1024;
  const Budget: ILdQueueBudget = nil): ILdConnection;

/// Wrap an existing or opening connection as a one-shot SDK rendezvous.
// Do not use the connection independently after handing it to this attempt.
function OwnConnectionAttempt(const Connection: ILdConnection): ILdConnectionAttempt;
```

<!-- END GENERATED API -->
