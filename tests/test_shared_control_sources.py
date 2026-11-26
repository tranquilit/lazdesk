"""Source-level regression guards. See MANUAL_SHARED_CONTROL.md for runtime tests."""
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
SERVER=(ROOT/'server/kvm_server.pas').read_text()
VIEW=(ROOT/'client/kvm_view_form.pas').read_text()


def routine(text, signature, following):
    return text.split(signature,1)[1].split(following,1)[0]


def test_control_is_per_authenticated_connection():
    assert 'FController' not in SERVER
    grant=routine(SERVER,'function TKvmServer.AcquireControl(', 'procedure TKvmServer.RelinquishControl')
    for token in ('FClients[I].Ready','FClients[I].Authenticated','FClients[I].CanControl',
                  'FClients[I].ControlEnabled:=True','FDesktopReason=KVM_SESSION_CHANGED'):
        assert token in grant
    release=routine(SERVER,'procedure TKvmServer.RelinquishControl(', 'function TKvmServer.InputAllowedLocked')
    assert 'ReleaseInputsLocked(FClients[I]);' in release
    assert 'if not KeepControl then' in release
    assert 'FClients[I].ControlEnabled:=False;' in release
    assert "'Z': RelinquishControl(ID,True);" in SERVER
    assert "'L': begin RelinquishControl(ID,False);" in SERVER


def test_every_input_handler_requires_permission_and_active_desktop():
    guard=routine(SERVER,'function TKvmServer.InputAllowedLocked(', 'procedure TKvmServer.HandleMouse')
    for token in ('Ready','Authenticated','CanControl','ControlEnabled','FDesktopAvailable',
                  'DesktopSessionAvailable','RetryInputReleasesLocked','not PendingInputReleasesLocked'):
        assert token in guard
    for handler,next_handler in [('HandleMouse','procedure TKvmServer.HandleKey'),
                                 ('HandleKey','procedure TKvmServer.HandleShortcut'),
                                 ('HandleShortcut','procedure TKvmServer.HandleRemoteLock'),
                                 ('HandleRemoteLock','procedure TKvmServer.HandleSecureAttention'),
                                 ('HandleSecureAttention','function TKvmServer.RejectText'),
                                 ('HandleWheel','procedure TKvmServer.SendText')]:
        assert 'InputAllowedLocked(' in routine(SERVER,'procedure TKvmServer.'+handler+'(',next_handler)
    assert 'InputAllowedLocked(I)' in routine(SERVER,'function TKvmServer.HandleText(', 'procedure TKvmServer.HandleWheel')
    assert 'FClients[I].ControlEnabled' in routine(SERVER,'function TKvmServer.ClipboardAllowed(', 'function TKvmServer.ClipboardReply')


def test_shared_held_inputs_and_disconnect_cleanup():
    release=routine(SERVER,'procedure TKvmServer.ReleaseInputsLocked(', 'function TKvmServer.PendingInputReleasesLocked')
    assert release.index('State.Keys[K] := False;') < release.index('if AnyKeyHeldLocked(K) then Continue;') < release.index('InjectKey(False, K)')
    assert release.index('State.Buttons[B] := False;') < release.index('if AnyButtonHeldLocked(B) then Continue;') < release.index('InjectMouse(2, B,')
    mouse=routine(SERVER,'procedure TKvmServer.HandleMouse(', 'procedure TKvmServer.HandleKey')
    assert mouse.count('AnyButtonHeldLocked(Button)')==2
    key=routine(SERVER,'procedure TKvmServer.HandleKey(', 'procedure TKvmServer.HandleShortcut')
    assert key.count('AnyKeyHeldLocked(VKey)')==2
    assert 'ReleaseInputsLocked(FClients[Index]);' in routine(SERVER,'procedure TKvmServer.RemoveClientLocked(', 'procedure TKvmServer.RemoveClient(')
    assert 'if AnyKeyHeldLocked(Modifiers[K]) then' in SERVER
    assert 'if not AnyKeyHeldLocked(Keys[K]) then' in SERVER


def test_temporary_pause_retains_intent_and_requires_server_grant_on_resume():
    desktop=routine(SERVER,'procedure TKvmServer.SetDesktopAvailable(', 'procedure TKvmServer.PublishDesktopState')
    assert 'ReleaseInputsLocked(FClients[I]);' in desktop
    assert 'if Reason=KVM_SESSION_CHANGED then FClients[I].ControlEnabled:=False;' in desktop
    assert desktop.count('ControlEnabled:=False')==1
    client=routine(VIEW,'procedure TKvmViewForm.ApplyDesktopState(', 'procedure TKvmViewForm.TextClick')
    assert 'FControlGranted := False;' in client
    assert client.index('if Reason=KVM_SESSION_CHANGED then') < client.index('FControl.Checked:=False;')
    assert 'FInputs.CancelQueued;' in client
    assert 'if (WasPaused or EpochChanged) and FControl.Enabled and FControl.Checked then\n      ControlClick(nil);' in client
    assert 'FControlGranted := not FDesktopPaused and FControl.Checked;' in VIEW
    assert 'not FDesktopPaused and FAuthorized and FRemoteControl and FControlGranted and FControl.Checked' in VIEW
    click=routine(VIEW,'procedure TKvmViewForm.ControlClick(', 'procedure TKvmViewForm.TryAutoRequestControl')
    assert '(FDesktopPaused and FControl.Checked)' in click
    assert "SendPacket('L');" in click
