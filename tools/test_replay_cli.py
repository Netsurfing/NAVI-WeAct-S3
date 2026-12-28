"""No hardware. Exercise the command-line entry and actual USB wire parser."""
from unittest.mock import patch
import replay
from s3_link import Link


class FakeUSB:
    def __init__(self):
        self.commands = []

    def reset_input_buffer(self):
        pass

    def write(self, data):
        self.commands.append(data)

    def read_until(self, *args):
        running = self.commands[-1] == b's3 replay\r'
        rc = -13 if self.commands[-1] == b's3 renew\r' else 0
        return (f'M 1 0 50 0 S3 1.1.1 {rc} {50 if running else 0} '
                f'{20 if running else 0} 0 0 4000 0 0 0 10 0 0 0 0 END').encode()

    def close(self):
        pass


def run(interrupt):
    link = Link.__new__(Link)
    link.usb = FakeUSB()
    with patch.object(replay, 'Link', return_value=link), patch('sys.argv', ['replay.py', 'COM7']), \
            patch('time.sleep', side_effect=KeyboardInterrupt if interrupt else None):
        try:
            replay.main()
        except KeyboardInterrupt:
            assert interrupt
    assert link.usb.commands == [b's3 status\r', b's3 replay\r',
                                 b's3 stop\r' if interrupt else b's3 renew\r']


if __name__ == '__main__':
    run(False)
    run(True)
    print('PASS: USB helper, heartbeat and Ctrl+C')
