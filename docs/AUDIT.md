# Assisted person's audit

The assisted host writes a separate local JSON Lines file for each admitted peer.
The default location is `GetAppConfigDir(False)/sessions`; set `AuditDirectory`
before Start. No remote command disables the audit. The file is created exclusively
with a generated GUID. Unix mode is 0600; on Windows the host must provide a private
per-user directory with a suitable inherited ACL. The directory is under the host's
control. The path is reported in `Sharing.Peers` while connected. The host should
provide access to the files after disconnect and a retention/deletion policy.

Every event has `seq`, UTC `utc`, monotonic `elapsed_ms`, `session`, `peer`, `event`,
`actor`, `detail`, `result`. `peer` is the identity supplied by the authenticated
host or a locally verified invitation, never an arbitrary network username. The
first event is `session.open`; `session.end` indicates an orderly logical close.
Absence of the closing event or a partial line means incomplete history. UTC
may jump if system time changes; order is established by sequence and elapsed time.

The journal records local viewing consent, authentication result, selection,
explicit `transport.unprotected` admissions in test-only cleartext mode,
control requests/grants/refusals/releases, held-input resets (`input.reset`) and
changes to permissions (bit mask:
view=1, keyboard=2, mouse=4, clipboard read=8, clipboard write=16), mouse actions/coordinates (normalized 0..65535 within displayed
crop), keyboard activity (down/up only), text/shortcut lengths, clipboard sizes,
results of injection, changes to desktop epoch, and closure reason. Each allowed
native action is journalled as requested before injection and a result afterwards.
`injected` means accepted by the native API, not proof of the effect in another
application. A denied or failed action is distinguishable from an accepted one.
Text contents, raw key values, clipboard contents, invitation tokens and images
are not recorded. Movement logs are rate-limited by the reference viewer; the
journal has a finite size limit. Not every action of the OS or application is
observable through LazDesk.

If a journal write fails, mark that peer dead, abort its channel and prevent more
remote actions. A post-action failure cannot undo an operation already injected.
An incomplete journal can therefore contain a request without its result. Writes
are not synchronously flushed to physical media for every action: abrupt OS failure
may lose a buffered tail. A local administrator can change or delete a log; sequence
checks are not a cryptographic signature or proof of non-repudiation.

## Read a journal

```sh
LazDeskAudit path/to/session.jsonl
python tools/inspect_audit.py path/to/session.jsonl
```

The Python tool checks bounded UTF-8 lines, exact fields, sequence, identity,
monotonic elapsed time and closing marker. Exit 0: structurally complete; 2:
incomplete; 1: invalid/unreadable. The Pascal console reader is a simple standalone
report, intended to avoid Python as a runtime dependency. Neither executes input.
No external logging infrastructure is required. Authenticated external storage,
signatures, GUI filtering and video are possible later extensions.
