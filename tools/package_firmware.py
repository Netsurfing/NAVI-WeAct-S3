"""Assemble the WeAct 16 MiB flash image from sysbuild and the original NAVIPCM1 pack."""
import argparse
import hashlib
import re
import struct
import subprocess
import zlib
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from littlefs import LittleFS, UserContext

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "firmware"
BOARD = "weact_esp32s3_b/esp32s3/procpu"
LAYOUT = {
    "boot_partition": (0, 0x10000),
    "sys_partition": (0x10000, 0x10000),
    "slot0_partition": (0x20000, 0x180000),
    "slot1_partition": (0x1A0000, 0x181000),
    "places_partition": (0x800000, 0x800000),
}
FS = dict(block_size=4096, block_count=2048, read_size=16, prog_size=16,
          cache_size=64, lookahead_size=32, block_cycles=512)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def validate_pack(data):
    check(16 <= len(data) <= 3 * 1024**2, "Invalid pack size")
    magic, count, checksum = struct.unpack_from("<8sII", data)
    check(magic == b"NAVIPCM1" and 0 < count <= 128, "Invalid voice header")
    check(zlib.crc32(data[16:]) == checksum, "Voice CRC mismatch")
    offset, names = 16 + count * 40, []
    for i in range(count):
        raw, pos, size = struct.unpack_from("<32sII", data, 16 + i * 40)
        name = raw.split(b"\0")[0]
        check(0 < len(name) < 32 and (not names or name > names[-1]), "Invalid name order")
        check(len(name.decode().encode("gbk")) <= 16, "Place does not fit S50 block 4")
        check(pos == offset and size > 0 and size % 2 == 0, "Invalid PCM entry")
        names.append(name)
        offset += size
    check(offset == len(data), "Invalid PCM length")
    return names


def read_voice(partition):
    fs = LittleFS(context=UserContext(buffer=bytearray(partition)), mount=False, **FS)
    fs.mount()  # Never auto-format while verifying an existing image.
    with fs.open("/places.bin", "rb") as f:
        payload = f.read()
    fs.unmount()
    return payload


def build_voice(pack):
    names = validate_pack(pack)
    ctx = UserContext(buffsize=FS["block_count"] * FS["block_size"])
    fs = LittleFS(context=ctx, mount=False, **FS)
    fs.format()
    fs.mount()
    with fs.open("/places.bin", "wb") as f:
        f.write(pack)
    fs.unmount()
    image = bytes(ctx.buffer)
    check(read_voice(image) == pack, "LittleFS readback mismatch")
    print(f"LittleFS verified: {len(names)} places, {len(pack)} bytes, CRC OK")
    return image


def verify_layout(folder, boot):
    dt = (folder / "zephyr.dts").read_text(encoding="utf-8")
    config = (folder / ".config").read_text(encoding="utf-8").splitlines()
    for label, (address, size) in LAYOUT.items():
        match = re.search(rf"{label}: partition@[0-9a-f]+\s*\{{[^}}]*?reg = <\s*(\w+)\s+(\w+)", dt)
        check(match and tuple(int(n, 0) for n in match.groups()) == (address, size), label)
    required = ['CONFIG_BOARD_TARGET="' + BOARD + '"', 'CONFIG_ESPTOOLPY_FLASHSIZE="16MB"']
    if boot:
        required += ["CONFIG_BOOT_VALIDATE_SLOT0=y", "CONFIG_BOOT_SWAP_USING_OFFSET=y",
                     "CONFIG_BOOT_SIGNATURE_TYPE_ECDSA_P256=y"]
    else:
        required += ["CONFIG_MCUBOOT_BOOTLOADER_MODE_SWAP_USING_OFFSET=y",
                     "CONFIG_U13T_GBK_TEXT=y", "CONFIG_AUDIO_CODEC_MAX98357A=y",
                     "CONFIG_PWM_LED_ESP32=y", "CONFIG_MCPWM_ESP32=y", "CONFIG_I2C=y", "CONFIG_NAVI_MOTOR=y",
                     "CONFIG_BT_PERIPHERAL=y", "CONFIG_MCUMGR_TRANSPORT_BT=y",
                     "CONFIG_MCUMGR_TRANSPORT_BT_PERM_RW_AUTHEN=y", "CONFIG_BT_APP_PASSKEY=y",
                     "CONFIG_USBD_CDC_ACM_CLASS=y", "CONFIG_MCUMGR_GRP_IMG=y",
                     "CONFIG_FILE_SYSTEM_LITTLEFS=y", "CONFIG_FLASH_PAGE_LAYOUT=y"]
    for flag in required:
        check(flag in config, f"Missing build option: {flag}")


def assemble(build, python, public):
    first, second = build / "mcuboot/zephyr", build / "navi-weact/zephyr"
    verify_layout(first, True)
    verify_layout(second, False)
    loader = (first / "zephyr.bin").read_bytes()
    signed = second / "zephyr.signed.bin"
    app = signed.read_bytes()
    check(loader[0] == 0xE9 and loader[12:14] == b"\x09\x00" and loader[3] >> 4 == 4,
          "Expected ESP32-S3 ROM image for 16 MB flash")
    check(len(loader) <= 0x10000 and len(app) < 0x180000 - 0x1000, "Image exceeds slot")
    key = serialization.load_pem_public_key(public.read_bytes())
    der = key.public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    check(der in loader, "Bootloader does not contain the selected public key")
    subprocess.run([python, "-m", "imgtool.main", "verify", "-k", public, signed], check=True)
    check(struct.unpack_from("<H", app, 8)[0] == 32, "Invalid header size")
    magic, entry, iram, _, length = struct.unpack_from("<5I", app, 32)
    check(magic == 0xACE637D3 and iram <= entry < iram + length, "Invalid S3 entry point")
    version = "%d.%d.%d" % struct.unpack_from("<BBH", app, 20)
    tweak = struct.unpack_from("<I", app, 24)[0]
    check(tweak == 0, "New firmware must use a three-part version")
    pack = (OUT / "places.bin").read_bytes()
    voice = build_voice(pack)
    flash = bytearray(b"\xff" * 0x1000000)
    flash[:len(loader)] = loader
    flash[0x20000:0x20000+len(app)] = app
    flash[0x800000:] = voice
    install = OUT / f"navi-weact-first-install-{version}.bin"
    update = OUT / f"navi-weact-update-{version}.bin"
    install.write_bytes(flash)
    update.write_bytes(app)
    data = install.read_bytes()
    check(len(data) == 0x1000000 and data[:len(loader)] == loader and
          data[0x20000:0x20000+len(app)] == update.read_bytes() and
          read_voice(data[0x800000:]) == pack, "Factory readback failed")
    files = (install, update, OUT / "places.bin", public)
    lines = [hashlib.sha256(path.read_bytes()).hexdigest() + "  " + path.name for path in files]
    (OUT / "SHA256SUMS").write_text("\n".join(lines) + "\n", encoding="ascii")
    print(f"Verified {install.name}: boot={len(loader)}, app={len(app)}, entry={entry:#x}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("build", type=Path)
    cli.add_argument("python", help="Python with imgtool")
    cli.add_argument("public", type=Path)
    args = cli.parse_args()
    assemble(args.build, args.python, args.public)
