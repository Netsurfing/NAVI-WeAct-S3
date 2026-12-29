"""Local JSON-lines transport for the Flutter desktop application."""
import asyncio
import contextlib
import json
from pathlib import Path
import re
import sys
from types import SimpleNamespace

from serial.tools import list_ports
from s3_link import Link
import update


class Bridge:
    link = None

    def close(self):
        link, self.link = self.link, None
        if link:
            try:
                if not link.legacy:
                    link.ask('stop')
            finally:
                link.close()

    def handle(self, op, arg=''):
        if op == 'ports':
            return dict(ports=[p.device for p in list_ports.comports() if (p.vid, p.pid) == (0x2fe3, 4)])
        if op == 'verify':
            with contextlib.redirect_stdout(None):
                blob, digest = update.verified(Path(arg))
            import struct
            return dict(hash=digest.hex(), size=len(blob), version=update.firmware_version(*struct.unpack_from('<BBHI', blob, 20)))
        if op == 'close':
            self.close()
            return {}
        if op == 'connect':
            if self.link or arg not in self.handle('ports')['ports']:
                raise ValueError('请刷新并选择可用接口')
            self.link = Link(arg)
            if self.link.legacy:
                return dict(legacy=True)
            op = 'status'
        if not self.link:
            raise ValueError('设备未连接')
        if op in ('test', 'confirm', 'info'):
            port = self.link.port
            self.link.close()
            self.link = None
            opts = SimpleNamespace(command='status' if op == 'info' else op, port=port, image=Path(arg))
            messages = []
            def report(msg):
                if msg.startswith('Upload '):
                    send(progress=int(msg[7:-1]))
                else:
                    messages.append(msg.strip())
            with contextlib.redirect_stdout(None):
                asyncio.run(update.manage(opts, report))
            return dict(message=messages[-1])
        if self.link.legacy:
            raise ValueError('旧版仅支持升级')
        key = None
        if op == 'pair' and self.link.usb and re.fullmatch('[0-9]{6}', arg):
            cmd = 'pin ' + arg
            key = arg
        elif op == 'volts' and re.fullmatch('[0-9]{1,6}', arg) and (
                arg == '0' or (1000 <= int(arg) <= 108001 and arg[-1] in '01')):
            cmd = 'volts ' + arg
        elif op == 'radio' and self.link.usb and arg in ('on', 'off', 'disable', 'auto'):
            cmd = 'radio ' + arg
        elif op in ('replay', 'renew') and self.link.usb and not arg:
            cmd = op
        elif op in ('status', 'stop', 'tone'):
            cmd = op
        elif op == 'led' and (arg in ('test', 'off') or (
                re.fullmatch('[0-9]{1,5},(100|[0-9]{1,2})', arg) and int(arg.split(',')[0]) <= 36001)):
            cmd = 'led ' + arg
        elif op == 'levels' and re.fullmatch('[0-9]{13}', arg) and (
                2700 <= int(arg[:5]) < int(arg[5:10]) <= 10800 and 1 <= int(arg[10:]) <= 600):
            cmd = 'levels ' + arg
        elif op == 'guard' and re.fullmatch('[0-9]{7,8}', arg):
            cmd = 'guard ' + arg
        elif op in ('start', 'keep', 'volume', 'shunt', 'dir', 'preset') and re.fullmatch('[0-9]{1,4}', arg):
            cmd = op + ' ' + arg
        else:
            raise ValueError('不支持的操作')
        state = self.link.ask(cmd)
        return dict(state=vars(state), key=key if not state.rc else None)


if __name__ == '__main__':
    output = sys.stdout.buffer
    def send(**obj):
        output.write((json.dumps(obj) + '\n').encode('ascii'))
        output.flush()

    bridge = Bridge()
    try:
        for line in sys.stdin.buffer:
            try:
                request = json.loads(line)
                send(**bridge.handle(**request))
            except Exception as exc:
                with contextlib.suppress(Exception):
                    bridge.close()
                send(error=str(exc) or type(exc).__name__)
    finally:
        bridge.close()
