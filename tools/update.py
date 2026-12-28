"""Verify and test an MCUboot update over the WeAct native USB CDC port."""
import argparse
import sys
import asyncio
from contextlib import asynccontextmanager
from hashlib import sha256
from pathlib import Path
from struct import unpack_from
from time import monotonic, sleep

import serial
from imgtool.image import Image, VerifyResult
from imgtool.keys import load
from smpclient import SMPClient
from smpclient.generics import error
from smpclient.requests.image_management import ImageStatesRead, ImageStatesWrite
from smpclient.requests.os_management import ResetWrite
from smpclient.transport.udp import SMPUDPTransport
from smpclient.transport.serial import BufferSize, SMPSerialTransport

FIRMWARE = (Path(sys._MEIPASS) if getattr(sys, "frozen", False) else Path(__file__).resolve().parents[1]) / "firmware"
BOARD = b"weact_esp32s3_b/esp32s3/procpu"


def firmware_version(major, minor, revision, build):
    base = f"{major}.{minor}.{revision}"
    return f"{base}+{build}" if build else base


def verified(path):
    if not 128 < path.stat().st_size < 0x17F000:
        raise ValueError("Select the WeAct signed update BIN, not a factory image.")
    data = path.read_bytes()
    header, protected, size = unpack_from("<HHI", data, 8)
    end = header + size + protected
    if header != 32 or unpack_from("<I", data, 32)[0] != 0xACE637D3 or end+4 > len(data):
        raise ValueError("Invalid Espressif MCUboot metadata.")
    magic, tlv = unpack_from("<HH", data, end)
    if magic != 0x6907 or end+tlv != len(data) or BOARD not in data[:end]:
        raise ValueError("Invalid WeAct image or size.")
    result, version, digest, _ = Image.verify(str(path), load(str(FIRMWARE / "navi-weact-public.pem")))
    if result != VerifyResult.OK or sha256(data[:end]).digest() != digest:
        raise ValueError("WeAct signature or image hash mismatch.")
    if sys.stdout:
        print("Verified NAVI", firmware_version(*version), digest.hex())
    return data, digest


def check_board(port):
    with serial.Serial(port, 115200, timeout=0.2, write_timeout=2) as uart:
        uart.write(b"\x03\r")
        sleep(0.3)
        uart.reset_input_buffer()
        uart.write(b"navi\r")
        reply = uart.read_until(BOARD, 4096)
        until = monotonic() + 3
        while BOARD not in reply and monotonic() < until:
            reply += uart.read(256)
        if BOARD not in reply or b"NAVI " not in reply:
            raise RuntimeError("No NAVI WeAct response. Check the native USB CDC port.")
        return reply


@asynccontextmanager
async def session(port):
    transport = SMPUDPTransport(mtu=1024) if port == "192.168.47.1" else SMPSerialTransport(BufferSize(buf_size=384, line_length=127),
                                   baudrate=115200, write_timeout=2)
    client = SMPClient(transport, port, timeout_s=10)
    try:
        await transport.connect(port, timeout_s=3)
        yield client
    finally:
        await client.disconnect()


async def request(client, command):
    reply = await client.request(command)
    if error(reply):
        raise RuntimeError(f"MCUmgr rejected {type(command).__name__}: {reply}")
    return reply


async def manage(args, report=print):
    if args.command != "status":
        blob, digest = verified(args.image)
        if args.command == "verify":
            return
    if args.port != "192.168.47.1":
        check_board(args.port)
    async with session(args.port) as client:
        images = (await request(client, ImageStatesRead())).images
        active = next(i for i in images if i.active and i.slot == 0)
        report(f"Active {active.version}, confirmed={active.confirmed}, hash={active.hash.hex()}")
        if args.command == "status":
            return
        if args.command == "confirm":
            if active.hash != digest:
                raise ValueError("The active image differs from the selected update.")
            if not active.confirmed:
                state = await request(client, ImageStatesWrite(confirm=True))
                if not any(i.active and i.confirmed and i.hash == digest for i in state.images):
                    raise RuntimeError("The board did not confirm the selected image.")
            report("Confirmed.")
            return
        if active.hash == digest:
            report("Already running the selected image.")
            return
        if not active.confirmed or any(i.pending for i in images):
            raise RuntimeError("Resolve the previous trial before requesting another update.")
        percent = -1
        async for off in client.upload(blob, first_timeout_s=60):
            step = 100 * off // len(blob)
            if step != percent:
                report(f"Upload {step}%")
                percent = step
        state = await request(client, ImageStatesRead())
        if not any(i.slot == 1 and i.hash == digest for i in state.images):
            raise RuntimeError("Slot 1 hash mismatch. Reboot cancelled.")
        state = await request(client, ImageStatesWrite(hash=digest, confirm=False))
        if not any(i.pending and i.hash == digest for i in state.images):
            raise RuntimeError("Trial boot was not scheduled.")
        await request(client, ResetWrite())
        report("\nReboot requested. Reconnect, check status, then confirm after testing.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["verify", "status", "test", "confirm"])
    parser.add_argument("--port", help="USB CDC COM port")
    parser.add_argument("--image", type=Path)
    opts = parser.parse_args()
    if opts.command != "verify" and not opts.port:
        parser.error("--port is required for device operations")
    if opts.command != "status" and opts.image is None:
        names = [line.split("  ", 1)[1] for line in
                 (FIRMWARE / "SHA256SUMS").read_text("ascii").splitlines()
                 if "  navi-weact-update-" in line]
        if len(names) != 1 or Path(names[0]).name != names[0]:
            parser.error("Provide a signed update with --image")
        opts.image = FIRMWARE / names[0]
    asyncio.run(manage(opts))
