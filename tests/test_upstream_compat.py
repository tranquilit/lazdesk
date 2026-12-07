"""Source contracts only, not a substitute for compiling the Pascal code."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def compact(name):
    return re.sub(r'\s+', '', (ROOT / name).read_text()).lower()


class UpstreamCompatibility(unittest.TestCase):
    def test_queue_lock_variants(self):
        code = compact('src/platform/host/kvm_transport.pas')
        for signature in ('functionTryLockOutgoing(Q:TSynLocked):Boolean;overload;',
                          'Result:=Q.Safe^.TryLock;',
                          '{$ifdeclared(TObjectOSLock)}',
                          'functionTryLockOutgoing(Q:TObjectOSLock):Boolean;overload;',
                          'Result:=Q.Safe.TryLock;',
                          'Q.Safe^.UnLock;', 'Q.Safe.UnLock;',
                          'ifnotTryLockOutgoing(Q)thenExit(kqrBusy);',
                          'finallyUnlockOutgoing(Q);end;'):
            self.assertIn(signature.lower(), code)

    def test_cursor_marker_contract(self):
        native = compact('src/platform/host/kvm_inject_win.pas')
        compositor = compact('src/desktop/interaction/lazdesk.cursor.pas')
        self.assertIn('outbits[i*4+0]:=255;outbits[i*4+1]:=255;outbits[i*4+2]:=255;outbits[i*4+3]:=0;', native)
        self.assertIn('ldcursorinvertpixel=#255#255#255#0;', compositor)
        self.assertIn('d[0]:=d[0]xor$ff;', compositor)
        self.assertIn('d[2]:=d[2]xor$ff;', compositor)

    def test_control_permissions_and_native_guard_not_removed(self):
        code = compact('src/session/lazdesk.session.server.pas')
        self.assertIn('result:=controlsandfhaveframeandrevisioncurrentandnotfinputsuspended', code)
        self.assertIn('ifnotaccessallowedthen', code)
        self.assertIn('ifnotcheckdesktopthenbeginstopsharing;', code)
        self.assertIn('peerinput:=fsharedinput.newpeer;', code)
        self.assertIn('if(j<>i)andfsessions[j].controlsthen', code)
        self.assertIn('((fpermissions*[lpmouse,lpkeyboard])<>[])', code)

    def test_windows_console_guard_contract(self):
        # Structural regression only: native semantics require a Windows test.
        code = compact('src/platform/lazdesk.platform.native.pas')
        body = code.split('functionwindowsdesktopaccess(outdiagnostic:string;outerrorcode:dword):boolean;overload;', 1)[1].split('functionwindowsdesktopaccess:boolean;overload;', 1)[0]
        self.assertIn("external'kernel32.dll'name'wtsgetactiveconsolesessionid';", code)
        self.assertIn('(sessionid=0)or(sessionid=dword($ffffffff))', body)
        self.assertIn('isconsole:=ldactiveconsolesessionid=sessionid;ifnotisconsolethenbeginifnotldwtsquery(', body)
        self.assertIn('(pdword(buf)^<>0)thenbegin', body)
        self.assertLess(body.index('finallyifbuf<>nilthenldwtsfree(buf);end;end;'),
                        body.index("desktopname(ldgetwindowstation,'winsta0')"))
        self.assertIn("desktopname(ldgetthreaddesktop(windows.getcurrentthreadid),'default')", body)
        self.assertIn('h:=ldopeninputdesktop(0,false,$0001);', body)
        self.assertIn("result:=desktopname(h,'default');", body)
        self.assertIn('ifresultandisconsoleand(ldactiveconsolesessionid<>sessionid)thenbeginresult:=false;', body)
        self.assertIn('{$ifdefwindows}fguardchecked:=0;{$endif}', code)
        self.assertIn('ifnot(resultin[lsok,lsunsupported])thenfguardlost:=true;', code)

    def test_drag_uses_visible_control_and_has_cleanup(self):
        code = compact('applications/client/LazDeskClient.lpr')
        self.assertIn('hit:=findcontrolatposition(p,false);', code)
        self.assertIn('setcapturecontrol(origin);', code)
        self.assertIn('if(v<>nil)and(getcapturecontrol=v)thensetcapturecontrol(nil);', code)
        self.assertIn('onchangebounds:=@windowboundschanged;', code)
        self.assertIn('onwindowstatechange:=@aviewer.windowboundschanged;', code)


if __name__ == '__main__':
    unittest.main()
