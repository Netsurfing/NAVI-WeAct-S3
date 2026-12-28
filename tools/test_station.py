"""Offline smoke tests. All board and network endpoints are synthetic."""
import asyncio
import socket
import threading
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import s3_link as station
import update

FRAME = b'S3 1.0.9+7 0 0 0 0 0 7400 -1000 -7400 0 10 50 1 0 a10 END'


class TestBench(unittest.TestCase):
    def test_firmware_versions(self):
        self.assertEqual(update.firmware_version(1, 1, 0, 0), '1.1.0')
        self.assertEqual(update.firmware_version(1, 0, 9, 18), '1.0.9+18')
        self.assertEqual(station.decode(FRAME.replace(b'1.0.9+7', b'1.1.0')).version, '1.1.0')

    def test_place_led(self):
        from types import SimpleNamespace
        from s3_bridge import Bridge
        self.assertFalse(hasattr(station.decode(FRAME), 'led_ticks'))
        state = station.decode(b'L 36001 75 1 0 D 0 P 1 V 7100 5000 1230 3 M 1 0 25 1 ' + FRAME)
        self.assertEqual((state.led_ticks, state.led_brightness, state.led_on, state.led_error),
                         (36001, 75, 1, 0))
        self.assertTrue(state.admin and not state.debug and state.guard == 3)
        calls = []
        bridge = Bridge()
        bridge.link = SimpleNamespace(usb=object(), legacy=False, ask=lambda cmd: calls.append(cmd) or state)
        for arg in ['0,0', '36001,100', 'test', 'off']:
            bridge.handle('led', arg)
        for arg in ['0,101', '36002,50', '-1,50', 'test start']:
            with self.assertRaises(ValueError):
                bridge.handle('led', arg)
        self.assertEqual(calls, ['led 0,0', 'led 36001,100', 'led test', 'led off'])

    def test_usb_replay(self):
        from types import SimpleNamespace
        from s3_bridge import Bridge
        calls = []
        bridge = Bridge()
        bridge.link = SimpleNamespace(usb=True, legacy=False,
                                      ask=lambda cmd: calls.append(cmd) or station.decode(FRAME))
        for op in ('replay', 'renew'):
            bridge.handle(op)
            with self.assertRaises(ValueError):
                bridge.handle(op, '100')
        bridge.link.usb = None
        for op in ('replay', 'renew'):
            with self.assertRaises(ValueError):
                bridge.handle(op)
        self.assertEqual(calls, ['replay', 'renew'])

    def test_motor_controls(self):
        from types import SimpleNamespace
        from s3_bridge import Bridge
        self.assertFalse(hasattr(station.decode(FRAME), 'dir'))
        frame = b'V 7100 5000 1230 3 M 1 0 25 1 ' + FRAME
        state = station.decode(frame)
        self.assertEqual((state.limit_mv, state.stable_ms, state.elapsed_ms, state.guard), (7100,5000,1230,3))
        self.assertEqual((state.dir, state.default_dir, state.preset, state.physical), (1, 0, 25, 1))
        calls = []
        def ask(cmd):
            calls.append(cmd)
            return state
        bridge = Bridge()
        bridge.link = SimpleNamespace(usb=object(), legacy=False, ask=ask)
        bridge.handle('dir', '1')
        bridge.handle('preset', '153')
        bridge.handle('guard', '7100050')
        self.assertEqual(calls, ['dir 1', 'preset 153', 'guard 7100050'])

    def test_radio_bridge_is_usb_only(self):
        from types import SimpleNamespace
        from s3_bridge import Bridge

        calls = []

        def ask(command):
            calls.append(command)
            return SimpleNamespace(rc=0, wifi=int(command.endswith('on')))

        bridge = Bridge()
        bridge.link = SimpleNamespace(usb=object(), legacy=False, ask=ask)
        self.assertEqual(bridge.handle('radio', 'on')['state']['wifi'], 1)
        self.assertEqual(bridge.handle('radio', 'off')['state']['wifi'], 0)
        self.assertEqual(calls, ['radio on', 'radio off'])
        with self.assertRaises(ValueError):
            bridge.handle('radio', 'toggle')
        bridge.link.usb = None
        with self.assertRaises(ValueError):
            bridge.handle('radio', 'on')

    def test_custom_password_is_encoded_and_usb_only(self):
        from types import SimpleNamespace
        from s3_bridge import Bridge, passphrase_hex

        calls = []

        def ask(command):
            calls.append(command)
            return SimpleNamespace(rc=0, wifi=0)

        bridge = Bridge()
        bridge.link = SimpleNamespace(usb=object(), legacy=False, ask=ask)
        password = 'Navi Test! 2026'
        reply = bridge.handle('pair', password)
        self.assertEqual(calls, ['pairhex ' + password.encode('ascii').hex()])
        self.assertEqual(reply['key'], password)
        self.assertEqual(passphrase_hex('12345678'), '3132333435363738')
        self.assertEqual(len(passphrase_hex('~' * 63)), 126)
        for bad in ('', '1234567', 'A' * 64, '密码密码密码密码', 'good\x1fpass', '密码abc123'):
            with self.assertRaises(ValueError):
                passphrase_hex(bad)
        bridge.link.usb = None
        with self.assertRaises(ValueError):
            bridge.handle('pair', password)

    def test_wireless_admin(self):
        from types import SimpleNamespace
        from s3_bridge import Bridge
        calls = []
        state = station.decode(b'D 1 P 1 V 7100 1000 1000 4 M 1 0 25 0 ' + FRAME)
        self.assertTrue(state.debug and state.admin)
        bridge = Bridge()
        bridge.link = SimpleNamespace(usb=None, legacy=False, close=lambda: None,
                                      ask=lambda cmd: calls.append(cmd) or state)
        bridge.handle('status')
        bridge.handle('pair', '12345678')
        bridge.handle('radio', 'off')
        self.assertEqual(calls, ['status', 'pairhex 3132333435363738', 'radio off'])
        self.assertIsNone(bridge.link)

    def test_decode(self):
        s = station.decode(b'uart:~$ s3 status\r\n' + FRAME + b'\r\n')
        self.assertEqual((s.mv, s.ma, s.mw, s.nonce), (7400, -1000, -7400, 'a10'))
        with self.assertRaises(ValueError):
            station.decode(FRAME[:-5])

    def test_udp(self):
        recv = []
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind(('127.0.0.1', 8833))
            sock.settimeout(2)
            def fake():
                for i in range(7):
                    buf, addr = sock.recvfrom(128)
                    recv.append(buf)
                    sock.sendto(FRAME, addr)
            thread = threading.Thread(target=fake)
            thread.start()
            with patch.object(station, 'AP', '127.0.0.1'):
                link = station.Link(station.AP)
                for cmd in ['start 15', 'keep 25', 'stop']:
                    link.ask(cmd)
                from s3_bridge import Bridge
                bridge = Bridge()
                bridge.link = link
                token = bridge.handle('status')['state']['nonce']
                for op in ('replay', 'renew'):
                    bridge.handle(op, token)
                    for bad in ('0', '', '123456789', 'ab stop'):
                        with self.assertRaises(ValueError):
                            bridge.handle(op, bad)
            thread.join()
        self.assertEqual(recv, [b'status', b'start 15,a10', b'keep 25', b'stop',
                                b'status', b'replay a10', b'renew a10'])

    def test_signed(self):
        name = next(line.split('  ')[-1] for line in (update.FIRMWARE / 'SHA256SUMS').read_text().splitlines()
                    if '-update-' in line)
        image, digest = update.verified(update.FIRMWARE / name)
        self.assertEqual(len(digest), 32)
        with tempfile.TemporaryDirectory() as tmp:
            f = Path(tmp) / 'corrupt.bin'
            f.write_bytes(image[:300] + bytes([image[300] ^ 1]) + image[301:])
            with self.assertRaises(ValueError):
                update.verified(f)


class TestUpgrade(unittest.IsolatedAsyncioTestCase):
    async def run_flow(self, action, mismatch=False):
        from contextlib import asynccontextmanager
        from types import SimpleNamespace as NS
        events = []
        hash1, hash2 = b'a' * 32, b'b' * 32

        class Board:
            trial = action == 'confirm'
            uploaded = pending = False
            confirmed = not trial

            async def upload(self, blob, first_timeout_s):
                events.append('upload')
                self.uploaded = True
                yield len(blob)

        board = Board()

        @asynccontextmanager
        async def connect(port):
            self.assertEqual(port, station.AP)
            yield board

        async def reply(client, cmd):
            events.append(type(cmd).__name__)
            if isinstance(cmd, update.ImageStatesWrite):
                if cmd.confirm:
                    client.confirmed = True
                else:
                    self.assertEqual(cmd.hash, hash2)
                    client.pending = True
            images = [NS(slot=0, version='test', hash=hash2 if client.trial and not mismatch else hash1,
                         active=True, confirmed=client.confirmed, pending=False)]
            if client.uploaded:
                images.append(NS(slot=1, hash=hash1 if mismatch else hash2, active=False,
                                 pending=client.pending, confirmed=False))
            return NS(images=images)

        args = NS(port=station.AP, command=action, image='test.bin')
        with patch.object(update, 'session', connect), patch.object(update, 'request', reply), \
                patch.object(update, 'verified', return_value=(b'BIN', hash2)):
            if mismatch:
                with self.assertRaises((ValueError, RuntimeError)):
                    await update.manage(args, lambda msg: None)
                self.assertNotIn('ResetWrite', events)
                self.assertNotIn('ImageStatesWrite', events)
            else:
                await update.manage(args, lambda msg: None)
        return events

    async def test_trial(self):
        self.assertEqual(await self.run_flow('test'), ['ImageStatesRead', 'upload', 'ImageStatesRead',
                                                     'ImageStatesWrite', 'ResetWrite'])

    async def test_confirm(self):
        self.assertEqual(await self.run_flow('confirm'), ['ImageStatesRead', 'ImageStatesWrite'])

    async def test_wrong_slot_and_wrong_active_hash(self):
        await self.run_flow('test', True)
        await self.run_flow('confirm', True)


if __name__ == '__main__':
    unittest.main()
