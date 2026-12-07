# Troubleshooting

| Symptom | Check / action |
|---|---|
| Duplicate identifiers, missing members or old unit signatures | Clean stale `.ppu`/`.o`, register the packages from this archive, rebuild dependencies; do not mix earlier source paths |
| Missing FCL JPEG units | Install FPC FCL image units; JPEG Pascal still needs FPReadJPEG/FPWriteJPEG |
| TurboJPEG or H.264 missing | Use `--codec=jpeg --jpeg-backend=pascal` or RAW/RLE; H.264 registration alone is not bridge availability |
| `Capture backend not registered` | Link correct native unit; backend names are platform-conditional; default `auto` not provided by Core |
| Linux guard unsupported / incomplete metadata | Check bridge beside executable, loginctl session identity, XRDP PAM/logind; strict by default. See [platforms](platforms.md) |
| No capture or black preview | Check actual session/portal permission, monitor, display and backend; lsAgain is normal, use deadline. No native capture on secure desktop |
| TLS handshake failed | Verify certificate/CA, matching host, private key, libraries and endpoint port. Do not disable verification to make TLS pass |
| Transport accepted but auth fails | Same protocol v9, selected codec, token and required lpView; check server diagnostics and client LastError |
| Client disconnects | Poll continuously; check reason, bounded queues, 10 s timeouts, worker completion. Do not block GUI timers with unrelated long tasks |
| Control checkbox enabled but input denied | Check granted permissions, ControlPending, ControlEnabled, DesktopPaused, presented frame, 3 s ACK freshness; another exclusive controller may hold control |
| Unicode punctuation missing / partial | Local Unicode mode vs remote key mode; SendText receipt, native keyboard backend/AltGr. Do not automatically replay partial text |
| Stuck key or button | ResetInput on focus loss; inspect shared input retries, reconnect only with local approval; verify native backend |
| Clipboard pending | Poll and consume ClipboardReply before next request; native busy retry bounded; manual sync only |
| Wrong monitor coordinates | Wait for matching DisplayLayout, MapPoint using current viewport; do not reuse old geometry after epoch |
| `validate/index recording: invalid` | Query ILdRecordingDiagnostics.LastError; inspect cleartext with `python tools/inspect_recording.py FILE`; check final end marker, timestamps, sequence/payload, protection mode |
| Recording `.part` remains | Interrupted or failed finalization; not a valid complete recording. Preserve for diagnosis; no automatic recovery |
| Slow JPEG or recording viewer | Lower FPS/quality, try TurboJPEG; index/encode/decode in examples may block owner LCL thread; avoid live mirror |

## Useful diagnostics

```pascal
if Client.Poll <> lsOk then WriteLn(Client.LastError);
if Supports(Reader, ILdRecordingDiagnostics, D) then
  WriteLn(D.LastError);
```

`Server.OnDiagnostic` receives messages without raw credentials. Use `Server.Stats`, `Client.PresentationStats` and transport disconnect reasons to isolate capture, encoding, queues and rendering. `LAZDESK_RAW_IMAGE=0` and `LAZDESK_DEFER_PRESENTATION=0` compare rendering paths. Use synthetic/memory examples to isolate native/transport failures. Report OS, Lazarus/FPC, exact revision and sanitized diagnostics; do not include tokens, session recordings or key material.

## Shared-capture development update

For `RPC_S_SERVER_UNAVAILABLE` during Windows capture, inspect the guard diagnostic and actual return status. `WTSQuerySessionInformationW` is local session verification, not the relay. First-chance exception logs can occur even if Windows handles the error internally.

The console-guard hotfix uses `WTSGetActiveConsoleSessionId` instead of `WTSQuerySessionInformationW` when the process belongs to the currently attached physical console session. This avoids the WTS RPC call in that case, even if Remote Desktop Services is not running. Rebuild the native package and the host executable; do not mix old PPUs and new sources. All desktop-name checks and the post-acquisition guard remain in place. The physical console ID is checked again after the desktop checks.

For an RDP or other non-console session the WTS query still verifies `WTSActive`. An unavailable WTS service, invalid result or disconnected session must not authorize capture. If exceptions remain, use `query session` and `Get-Process -Id <host-pid> | Select-Object Id,SessionId` to identify the host session, and inspect TermService and the guard diagnostic. Do not disable the guard, globally suppress RPC exceptions, or recreate a revoked source in a tight loop. `OpenInputDesktop` alone is not sufficient for disconnected sessions.

See the [desktop guard contract](../reference/desktop.md) and Microsoft's [physical console session API](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-wtsgetactiveconsolesessionid).

