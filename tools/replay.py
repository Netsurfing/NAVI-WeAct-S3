"""USB-only one-shot replay with a dead-man heartbeat."""
import argparse
import time

from s3_link import Link


def replay(link):
    initial = link.ask('status')
    if initial.target or initial.fault:
        raise RuntimeError(f'Busy or fault: target={initial.target} fault={initial.fault}')
    active = True
    try:
        state = link.ask('replay')
        if state.rc:
            active = False
            raise RuntimeError(f'Replay refused: rc={state.rc} fault={state.fault}')
        while state.target:
            print(f'dir={state.dir} set={state.target}% PWM={state.duty}%', flush=True)
            time.sleep(.25)
            state = link.ask('renew')
            if state.rc and state.target:
                raise RuntimeError(f'Heartbeat rejected: {state.rc}')
        active = False
        if state.fault:
            raise RuntimeError(f'Replay interrupted: fault={state.fault}')
        print('Motor stopped')
    finally:
        if active:
            link.ask('stop')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port', help='NAVI USB CDC port, e.g. COM7')
    args = parser.parse_args()
    if not args.port.upper().startswith('COM') or not args.port[3:].isdigit():
        parser.error('Specify a Windows COM port')
    link = Link(args.port)
    try:
        replay(link)
    finally:
        link.close()


if __name__ == '__main__':
    main()
