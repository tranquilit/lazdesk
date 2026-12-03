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
| Transport accepted but auth fails | Same protocol v7, selected codec, token and required lpView; check server diagnostics and client LastError |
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
