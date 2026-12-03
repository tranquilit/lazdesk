"""Source contracts only, not a substitute for compiling the Pascal code."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


def compact(name):
    return re.sub(r'\s+', '', (ROOT / name).read_text()).lower()


class UpstreamCompatibility(unittest.TestCase):
    def test_queue_lock_variants(self):
        code = compact('vendor/lazdesk/server/kvm_transport.pas')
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
        native = compact('vendor/lazdesk/server/kvm_inject_win.pas')
        compositor = compact('src/lazdesk.cursor.pas')
        self.assertIn('outbits[i*4+0]:=255;outbits[i*4+1]:=255;outbits[i*4+2]:=255;outbits[i*4+3]:=0;', native)
        self.assertIn('ldcursorinvertpixel=#255#255#255#0;', compositor)
        self.assertIn('d[0]:=d[0]xor$ff;', compositor)
        self.assertIn('d[2]:=d[2]xor$ff;', compositor)

    def test_control_permissions_and_native_guard_not_removed(self):
        code = compact('src/lazdesk.session.pas')
        self.assertIn('result:=controlsandfhaveframeandrevisioncurrentandnotfinputsuspended', code)
        self.assertIn('ifnotaccessallowedthen', code)
        self.assertIn('ifnotcheckdesktopthenbeginstopsharing;', code)
        self.assertIn('peerinput:=fsharedinput.newpeer;', code)
        self.assertIn('if(j<>i)andfsessions[j].controlsthen', code)
        self.assertIn('((fpermissions*[lpmouse,lpkeyboard])<>[])', code)

    def test_drag_uses_visible_control_and_has_cleanup(self):
        code = compact('applications/client/LazDeskNextClient.lpr')
        self.assertIn('hit:=findcontrolatposition(p,false);', code)
        self.assertIn('setcapturecontrol(origin);', code)
        self.assertIn('if(v<>nil)and(getcapturecontrol=v)thensetcapturecontrol(nil);', code)
        self.assertIn('onchangebounds:=@windowboundschanged;', code)
        self.assertIn('onwindowstatechange:=@aviewer.windowboundschanged;', code)


if __name__ == '__main__':
    unittest.main()
