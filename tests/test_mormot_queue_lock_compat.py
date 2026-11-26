"""Source contract for legacy/current mORMot2 queue locks (not a Pascal build)."""
from pathlib import Path
import unittest

SOURCE = (Path(__file__).resolve().parents[1] / 'server/kvm_transport.pas').read_text()

class MormotQueueLockCompat(unittest.TestCase):
    def test_both_safe_types_have_nonblocking_lock(self):
        self.assertIn('function TryLockOutgoing(Q: TSynLocked): Boolean; overload;', SOURCE)
        self.assertIn('Result := Q.Safe^.TryLock;', SOURCE)
        self.assertIn('{$if declared(TObjectOSLock)}', SOURCE)
        self.assertIn('function TryLockOutgoing(Q: TObjectOSLock): Boolean; overload;', SOURCE)
        self.assertIn('Result := Q.Safe.TryLock;', SOURCE)

    def test_lock_and_unlock_dispatch_to_same_variant(self):
        self.assertIn('procedure UnlockOutgoing(Q: TSynLocked); overload;', SOURCE)
        self.assertIn('Q.Safe^.UnLock;', SOURCE)
        self.assertIn('procedure UnlockOutgoing(Q: TObjectOSLock); overload;', SOURCE)
        self.assertIn('Q.Safe.UnLock;', SOURCE)
        self.assertIn('if not TryLockOutgoing(Q) then Exit(kqrBusy);', SOURCE)
        self.assertIn('finally UnlockOutgoing(Q); end;', SOURCE)

if __name__ == '__main__':
    unittest.main()
