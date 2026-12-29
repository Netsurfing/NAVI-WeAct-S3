import re
import time
from types import SimpleNamespace
import serial
import update



def decode(data):
    line = data.split(b'S3 ')[-1].split(b' END')[0].decode('ascii').split()
    if b'S3 ' not in data or b' END' not in data or len(line) != 15:
        raise ValueError('未收到完整 S3 状态')
    extra = re.search(rb'M ([01]) ([01]) (100|[0-9]{1,2}) ([01]) S3 ', data)
    motor = dict(zip(('dir', 'default_dir', 'preset', 'physical'), map(int, extra.groups()))) if extra else {}
    threshold = re.search(rb'T ([0-9]{1,5}) R ', data)
    if threshold:
        motor['start_mv'] = int(threshold[1])
    motor['resume_wait'] = b'R 1 B ' in data
    policy = re.search(rb'B ([01]) E ', data)
    if policy:
        motor['ble_auto'] = int(policy[1])
    setting = re.search(rb'E ([0-9]{1,6}) L ', data)
    if setting:
        motor['volts'] = int(setting[1])
    led = re.search(rb'L ([0-9]{1,5}) (100|[0-9]{1,2}) ([01]) (-?[0-9]{1,5}) D ', data)
    if led and int(led[1]) <= 36001:
        motor.update(zip(('led_ticks', 'led_brightness', 'led_on', 'led_error'), map(int, led.groups())))
    guard = re.search(rb'V ([0-9]+) ([0-9]+) ([0-9]+) ([0-6]) M ', data)
    if b'D 0 P ' in data or b'D 1 P ' in data:
        motor['debug'] = b'D 1 P ' in data
    if guard:
        motor.update(zip(('limit_mv', 'stable_ms', 'elapsed_ms', 'guard'), map(int, guard.groups())))
    return SimpleNamespace(**motor, admin=b"P 1 V " in data, version=line[0], nonce=line[-1], **dict(zip(
        'rc target duty fault ina mv ma mw alert shunt volume ble ble_error'.split(),
        map(int, line[1:-1]), strict=True)))


class Link:
    def __init__(self, port):
        self.port = port
        reply = update.check_board(port)
        self.usb = serial.Serial(port, 115200, timeout=.08, write_timeout=.3)
        self.legacy = b'1.0.9+6' in reply

    def close(self):
        if self.usb:
            self.usb.close()

    def ask(self, cmd):
        self.usb.reset_input_buffer()
        self.usb.write(('s3 ' + cmd + '\r').encode())
        timeout = 5 if cmd.startswith('radio ') else 3 if cmd.startswith(('pin ', 'volts ', 'volume', 'preset', 'guard', 'levels', 'led ')) else .65
        end = time.monotonic() + timeout
        reply = b''
        while time.monotonic() < end:
            reply += self.usb.read_until(b' END', 1024)
            if b' END' in reply:
                break
        return decode(reply)
