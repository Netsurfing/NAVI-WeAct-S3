"""Host checks for the original U13T C decoder and the distributed voice image."""
import ctypes as ct
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import array
import math
import struct
from pathlib import Path
from package_firmware import OUT, ROOT, read_voice, validate_pack


def motor_simulation():
    """Run production control and conversion functions against stub GPIO and time."""
    src = ROOT / "apps/navi-weact/src"
    motor = (src / "motor.c").read_text("utf-8")
    ina = (src / "ina.c").read_text("utf-8")
    led = (src / "place_led.c").read_text("utf-8")
    link = (src / "link.c").read_text("utf-8")
    return """
#include <errno.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#define LOG_INF(...) ((void)0)
#define ARRAY_SIZE(a) (sizeof(a)/sizeof((a)[0]))
#ifndef ENODATA
#define ENODATA 61
#endif
#define MIN(a,b) ((a)<(b)?(a):(b))
#define DIV_ROUND_CLOSEST(n,d) (((n)<0?(n)-(d)/2:(n)+(d)/2)/(d))
#define k_mutex_lock(a,b) ((void)0)
#define k_mutex_unlock(a) ((void)0)
#define atomic_set(a,b) (*(a)=(b))
typedef int atomic_t;
extern atomic_t updating;
static int64_t clock_ms;
static int fault, key, awake, pulse, backpulse, run, stored;
static int voltage=7900, saved_guard;
static int write_voltage(uint32_t v) { return 0; }
static int write_guard(uint32_t v,uint32_t start) { saved_guard=v; return 0; }
static int store_drive(uint8_t v) { stored=v; return 0; }
static struct { int period; } drive = {50000}, back = {50000};
#define k_uptime_get() clock_ms
#define gpio_pin_get_dt(p) (*(p))
#define gpio_pin_set_dt(p,v) ((*(p)=(v)),0)
#define pwm_set_pulse_dt(p,v) ((*((p) == &drive ? &pulse : &backpulse)=(v)),0)
struct reading { int mv, ma, mw, alert, shunt, error; };
static int taps, toggles;
static void debug_audio(int v) { taps++; }
static void radio_toggle(void) { toggles++; }
static int atomic_clear(atomic_t *p) { int v=*p; *p=0; return v; }
struct device;
static const struct device *bus;
#define INA226_ADDR_FIRST 0x40
#define INA226_ADDR_LAST 0x4f
#define INA226_MANUFACTURER 0x5449
#define INA226_DEVICE_ID 0x226
static uint16_t sim_manufacturer[16], sim_device_id[16];
static bool sim_present[16];
static int sim_reads;
static uint16_t sys_get_be16(const uint8_t *p) { return ((uint16_t)p[0] << 8) | p[1]; }
static int i2c_write_read(const struct device *dev, uint16_t address, const void *write_buf,
                          size_t write_len, void *read_buf, size_t read_len) {
    uint8_t reg = *(const uint8_t *)write_buf;
    unsigned slot = address - 0x40;
    sim_reads++;
    if (!dev && write_len == 1 && read_len == 2 && slot < 16 && sim_present[slot]) {
        uint16_t value = reg == 0xfe ? sim_manufacturer[slot]
                        : reg == 0xff ? sim_device_id[slot] : 0;
        ((uint8_t *)read_buf)[0] = value >> 8;
        ((uint8_t *)read_buf)[1] = value & 0xff;
        return 0;
    }
    return -ENODEV;
}
""" + motor[motor.index("static bool ready"):motor.index("static void monitor")] + ina[
        ina.index("static int read16"):ina.index("static void convert")] + ina[
        ina.index("static void convert"):ina.index("static void sample")] + link[link.index("#define PSK_MIN_LEN"):link.index("static int password_read")] + """
static void key_poll(int down) {
    static int held, gap, clicks;
    static bool consumed=true;
    key=down;
    clock_ms+=10;
    motor_sample(voltage,0);
""" + motor[motor.index("k_mutex_lock", motor.index("int down =")):motor.index("k_msleep(10)")] + """
}
static void presses(int count, int down) {
    while (count--) key_poll(down);
}
static void supply(int count) {
    while(count--) { clock_ms+=10; motor_sample(voltage,0); }
}
#define CHECK(x) if (!(x)) return __LINE__
#include <stdlib.h>
#undef pwm_set_pulse_dt
static struct { uint32_t period; } indicator = {1000000};
static uint32_t led_saved, led_pulse;
static int led_write_error;
static int save_led(uint32_t v) { if (!led_write_error) led_saved=v; return led_write_error; }
struct k_work;
#define pwm_set_pulse_dt(p,v) ((led_pulse=(v)),0)
#define pwm_is_ready_dt(p) 1
#define K_WORK_DELAYABLE_DEFINE(name,handler) int name
#define k_work_reschedule(w,d) ((void)0)
#define k_work_cancel_delayable(w) ((void)0)
#define ARG_UNUSED(x) ((void)(x))
""" + led[led.index("#define LED_LATCH"):led.index("static int init_led")] + """
int simulate_motor(void) {
    struct reading r={0};
    uint16_t found=0;
    char pin[7]="123456";
    CHECK(pin_open_result(0,true,pin)==0 && !strcmp(pin,"123456"));
    CHECK(pin_open_result(-EIO,true,pin)==-EIO && !strcmp(pin,"123456"));
    CHECK(pin_open_result(-ENOENT,false,pin)==-ENOENT && !strcmp(pin,"123456"));
    CHECK(pin_open_result(-ENOENT,true,pin)==6 && !strcmp(pin,"000000"));
    CHECK(!passphrase_valid((const uint8_t *)pin,6));
    CHECK(!passphrase_valid((const uint8_t *)"012345",6));
    CHECK(passphrase_valid((const uint8_t *)"12345a",6)<0 && passphrase_valid((const uint8_t *)"12345",5)<0);
    memset(sim_present,0,sizeof(sim_present));
    sim_reads=0;
    CHECK(detect_address(&found)==-ENODEV && sim_reads==16);
    sim_present[0]=sim_present[1]=sim_present[4]=true;
    sim_manufacturer[0]=0x5448; sim_device_id[0]=0x2260;
    sim_manufacturer[1]=0x5449; sim_device_id[1]=0x2250;
    sim_manufacturer[4]=0x5449; sim_device_id[4]=0x2260;
    CHECK(!detect_address(&found) && found==0x44);
    CHECK(!passphrase_valid((const uint8_t *)"012345",6));
    CHECK(passphrase_valid((const uint8_t *)"12345a",6)<0 && passphrase_valid((const uint8_t *)"12345",5)<0);
    memset(sim_present,0,sizeof(sim_present));
    sim_present[15]=true;
    sim_manufacturer[15]=0x5449; sim_device_id[15]=0x2261;
    CHECK(!detect_address(&found) && found==0x4f);
    CHECK(!passphrase_valid((const uint8_t *)"012345",6));
    CHECK(passphrase_valid((const uint8_t *)"12345a",6)<0 && passphrase_valid((const uint8_t *)"12345",5)<0);
    memset(sim_present,0,sizeof(sim_present));
    sim_present[0]=true;
    sim_manufacturer[0]=0x5449; sim_device_id[0]=0x2260;
    sim_reads=0;
    CHECK(!detect_address(&found) && found==0x40 && sim_reads==2);
    r.shunt=10;
    convert(&r,5920,8000);
    CHECK(r.mv==7400 && r.ma==2000 && r.mw==14800);
    convert(&r,5920,-4000);
    CHECK(r.ma==-1000 && r.mw==-7400);
    r.shunt=100;
    convert(&r,5920,8000);
    CHECK(r.mv==7400 && r.ma==200 && r.mw==1480);
    convert(&r,5920,-4000);
    CHECK(r.ma==-100 && r.mw==-740);
    convert(&r,5920,32767);
    CHECK(r.error==-ERANGE);
    ready=true;
    supply(15);
    CHECK(motor_cmd("start",20)<0 && !target);
    CHECK(guard_save(2699001,0)<0 && guard_save(7000000,0)<0 && guard_save(7000601,0)<0);
    CHECK(!guard_save(7000001,0) && saved_guard==7000001);
    supply(10);
    CHECK(motor_cmd("start",20)<0);
    voltage=7000; supply(1); voltage=7900; supply(10);
    CHECK(!qualified(clock_ms)); supply(1); CHECK(qualified(clock_ms));
    CHECK(motor_cmd("start",0)<0 && motor_cmd("start",101)<0);
    CHECK(motor_reserve_update() && motor_cmd("start",25)<0);
    motor_release_update();
    CHECK(!motor_cmd("start",100) && awake && !motor_reserve_update());
    CHECK(guard_save(7000002,0)<0);
    supply(100);
    CHECK(actual==50 && !motor_cmd("keep",100));
    supply(100);
    CHECK(pulse==50000 && actual==100);
    CHECK(!motor_cmd("keep",20));
    supply(1);
    CHECK(actual==20 && pulse==10000);
    clock_ms+=1510;
    tick(clock_ms);
    CHECK(!awake && !target && !pulse && motor_cmd("keep",50)<0);
    supply(81);
    CHECK(!motor_cmd("start",40));
    key=1; tick(clock_ms);
    CHECK(!awake && motor_cmd("start",50)<0);
    key=0;
    supply(81);
    CHECK(!motor_cmd("start",40));
    fault=1; tick(clock_ms);
    CHECK(!awake && !pulse && failed && motor_cmd("start",50)<0);
    fault=0; supply(81);
    CHECK(!motor_cmd("start",30) && !motor_cmd("stop",0) && !awake);
    motor_image_guard();
    CHECK(motor_cmd("start",30)<0);
    supply(250);
    CHECK(!motor_cmd("start",30) && !motor_cmd("stop",0));
    presses(2,0);
    presses(7,1); presses(38,0);
    CHECK(feedback==18 && !toggles && !taps);
    feedback=0;
    presses(7,1); presses(10,0); presses(8,1); presses(40,0);
    CHECK(taps==1 && !toggles && feedback==0);
    presses(250,1); presses(42,0);
    CHECK(taps==1 && toggles==1 && !feedback);
    supply(81);
    CHECK(!motor_cmd("start",40));
    presses(230,1); presses(42,0);
    CHECK(!awake && !target && toggles==1 && taps==1 && !feedback);
    for (int i=0;i<3;i++) { presses(6,1); presses(9,0); }
    presses(45,0);
    CHECK(motor_debug() && !reverse && taps==1 && !feedback && !target);
    CHECK(motor_cmd("start",20)<0 && !motor_reserve_update());
    run=1; presses(100,0); CHECK(!target); run=0;
    for(int i=0;i<2;i++) { presses(6,1); presses(9,0); }
    presses(40,0); CHECK(reverse && taps==1);
    presses(59,1); CHECK(!target);
    presses(1,1); CHECK(jogging && target==50 && awake);
    presses(220,1); CHECK(actual==50 && backpulse==25000 && !pulse && toggles==1);
    presses(1,0); CHECK(!target && !jogging && awake && pulse==50000 && backpulse==50000);
    presses(30,0); CHECK(!pulse && !backpulse && !awake);
    presses(60,0); presses(80,1); CHECK(jogging);
    voltage=7000; presses(1,1); CHECK(!target && !awake);
    voltage=7900; presses(150,1); CHECK(!target);
    presses(10,0); presses(80,1); CHECK(jogging);
    CHECK(!motor_cmd("stop",0) && !target && brake_until);
    presses(120,1); CHECK(!target && !awake);
    presses(10,0);
    for (int i=0;i<3;i++) { presses(6,1); presses(9,0); }
    presses(45,0); CHECK(!motor_debug() && reverse && !target);
    CHECK(reverse && taps==1 && !feedback && !target);
    CHECK(motor_save(101)<0 && motor_save(229)<0 && !motor_save(153));
    restore_drive(0);
    restore_drive(stored);
    CHECK(saved_dir && reverse && saved_speed==25);
    run=1; presses(100,0);
    CHECK(!target);
    run=0; presses(5,0); run=1; presses(3,0);
    CHECK(!target);
    presses(200,0);
    CHECK(physical && target==25 && !pulse && backpulse==12500);
    CHECK(motor_cmd("keep",90)<0 && motor_cmd("dir",0)<0 && motor_save(1)<0);
    CHECK(!motor_cmd("stop",0));
    presses(100,0); CHECK(!target && !backpulse);
    run=0; presses(5,0); run=1; presses(10,0);
    CHECK(target==25);
    run=0; presses(1,0); CHECK(!target && !awake);
    presses(100,0); run=1; presses(10,0);
    fault=1; presses(1,0); fault=0; presses(100,0);
    CHECK(!target && !awake);
    run=0; presses(5,0); CHECK(!motor_save(0));
    presses(5,0); run=1; presses(10,0); CHECK(!target);
    run=0; presses(5,0);
    CHECK(!motor_save(100) && !guard_save(7000002,0));
    voltage=7000; presses(30,0); run=1; presses(40,0);
    CHECK(pending && !target && !awake);
    voltage=7800; presses(18,0); CHECK(!target);
    voltage=6950; presses(1,0); voltage=7800; presses(20,0); CHECK(!target);
    presses(1,0); CHECK(target==100 && actual==0);
    presses(60,0); CHECK(actual==30);
    voltage=7060; presses(1,0); CHECK(actual==25 && limiting);
    voltage=7100; presses(20,0); CHECK(actual==25);
    voltage=7800; presses(10,0); CHECK(actual==30);
    voltage=7000; presses(1,0); CHECK(!target && !awake && !pulse);
    voltage=7800; presses(150,0); CHECK(!target);
    run=0; presses(5,0); run=1; presses(12,0);
    CHECK(actual>0); motor_sample(0,-EIO); CHECK(!target && !awake);
    presses(150,0); CHECK(!target);
    run=0; presses(5,0); CHECK(!motor_cmd("start",30));
    supply(10); clock_ms+=41; tick(clock_ms); CHECK(!target && !awake);
    supply(100); CHECK(!motor_cmd("start",30));
    supply(10); voltage=6999; supply(1); CHECK(!target && !awake);

    run=0; voltage=8100; presses(125,0);
    for(int i=0;i<3;i++) { presses(5,1);presses(8,0); }
    CHECK(motor_debug());
    CHECK(motor_save(32)<0 && motor_cmd("start",30)<0 && guard_save(7100002,0)<0);
    presses(5,1); presses(8,0); presses(80,1);
    CHECK(!jogging && !target && !awake);
    presses(45,0);
    presses(240,1); CHECK(jogging && target==50 && pulse==25000 && !backpulse);
    run=1; presses(1,1); CHECK(!target && brake_until && awake);
    fault=1; presses(1,1); CHECK(!pulse && !backpulse && !awake);
    fault=0;run=0;presses(170,1);CHECK(!target && !awake);
    presses(10,0);presses(70,1);CHECK(jogging);
    clock_ms+=41;tick(clock_ms);CHECK(!target && !awake);
    presses(110,1);CHECK(!target && !awake);
    presses(10,0);
    for(int i=0;i<3;i++){presses(6,1); presses(9,0);}
    CHECK(!motor_debug() && !target);
    run=0; fault=0; key=0; clock_ms+=3000;
    CHECK(!voltage_save(40001) && voltage_setting()==40001);
    CHECK(voltage_save(40002)<0 && voltage_save(108011)<0);
    CHECK(voltage_duty(8000)==50 && voltage_duty(6000)==67 && voltage_duty(3500)==100);
    configure_guard(3000010,0); CHECK(start_mv==3001 && stable_ms==1000);
    CHECK(guard_save(3000001,3000)<0 && guard_save(3000001,2900)<0);
    CHECK(guard_save(3000001,10801)<0 && !guard_save(3000001,5000));
    CHECK(guard_save(3000001,0)<0);
    voltage=2900; presses(50,0); int slow= motor_green_period();
    voltage=4200; presses(50,0); int mid= motor_green_period();
    voltage=4999; presses(50,0); CHECK(slow>mid && mid>motor_green_period());
    CHECK(!qualified(clock_ms) && motor_green_period()>0);
    voltage=5000; presses(1,0); CHECK(motor_green_period()==0 && !qualified(clock_ms));
    presses(10,0); CHECK(qualified(clock_ms));
    run=1; presses(6,0); CHECK(physical && actual==1);
    voltage=4000; presses(10,0); CHECK(physical && actual>1 && !qualified(clock_ms));
    voltage=3000; presses(1,0); CHECK(!target && !awake);
    voltage=4100; presses(100,0); CHECK(!target);
    disarm(); boot_pending=true; presses(120,0); CHECK(!target && boot_pending);
    voltage=5000; presses(1,0); CHECK(physical && !actual);
    run=0; presses(1,0); CHECK(!target); presses(100,0);
    configure_guard(2700100,0);
    bool waiting; int threshold, start_level, duration, elapsed;
    for(int cancel=0;cancel<4;cancel++){
        disarm(); boot_pending=true; run=1; voltage=2500;
        presses(120,0); CHECK(boot_pending && !awake && !target);
        if(cancel==0){run=0; presses(1,0); run=1;}
        if(cancel==1){presses(1,1);}
        if(cancel==2){fault=1; presses(1,0); fault=0;}
        if(cancel==3){CHECK(!motor_cmd("stop",0));}
        voltage=8000; presses(1100,0);
        CHECK(!boot_pending && !target && !awake);
    }
    disarm(); boot_pending=true; run=1; voltage=2700;
    presses(6000,0); CHECK(boot_pending && pushed==4 && !awake && !actual);
    CHECK(guard_status(&threshold,&start_level,&duration,&elapsed,&waiting)==2 && waiting && motor_green_period()>0);
    motor_sample(0,-EIO); clock_ms+=2000; poll_run(0);
    CHECK(guard_status(&threshold,&start_level,&duration,&elapsed,&waiting)==1 && waiting);
    CHECK(!target && !awake);
    voltage=8000; presses(2,0); CHECK(physical && actual==0 && !boot_pending);
    for(int step=1;step<=50;step++) {
        presses(1,0); CHECK(actual==step);
        presses(1,0); CHECK(actual==step);
    }
    presses(4,0); CHECK(actual==50);
    voltage=3500; presses(1,0); CHECK(actual==51);
    presses(98,0); CHECK(actual==100);
    voltage=8000; presses(1,0); CHECK(actual==50);
    voltage=3500; presses(1,0); CHECK(actual==50);
    presses(1,0); CHECK(actual==51);
    voltage=2700; presses(1,0); CHECK(!target && !awake);
    voltage=8000; presses(1050,0); CHECK(!target);
    run=0; presses(6,0); voltage=3500; run=1;
    presses(4,0); CHECK(physical && !actual);
    presses(20,0); CHECK(actual==10);
    run=0; presses(1,0); CHECK(!target && !actual && !awake);
    presses(1050,0); CHECK(motor_green_period()==0);
    fault=1; CHECK(motor_green_period()<0); fault=0;
    key=1; CHECK(motor_green_period()==0); key=0;
    run=1; presses(6,0); CHECK(actual==1 && motor_green_period()<0);
    motor_sample(0,-EIO); CHECK(!target && !actual && !awake);
    run=0; presses(6,0); CHECK(!voltage_save(0));
    CHECK(!lit && ticks==10 && percent==50);
    place_led_hit(); CHECK(lit && led_pulse==500000);
    clock_ms+=900; place_led_hit();
    clock_ms+=100; expire_led(NULL); CHECK(lit);
    clock_ms+=900; expire_led(NULL); CHECK(!lit && !led_pulse);
    CHECK(place_led_command("123,101")<0 && place_led_command("36002,1")<0);
    CHECK(place_led_command("0,")<0 && place_led_command("-1,1")<0);
    CHECK(!place_led_command("36001,100") && led_saved==36001100 && !lit);
    CHECK(!place_led_command("test") && lit && led_pulse==1000000);
    clock_ms+=7200000; expire_led(NULL); CHECK(lit);
    CHECK(motor_reserve_update());
    CHECK(place_led_command("20,30")==-EBUSY && !place_led_command("off") && !lit);
    motor_release_update();
    CHECK(!place_led_command("0,75")); place_led_hit(); CHECK(!lit);
    CHECK(!place_led_command("10,0")); place_led_hit(); CHECK(!lit);
    led_write_error=-EIO;
    CHECK(place_led_command("100,100")==-EIO && !percent && !reserved);
    restore_led(15025,0); CHECK(!percent);
    restore_led(15025,~15025U); CHECK(ticks==15 && percent==25 && !lit);
    place_led_hit(); CHECK(led_pulse==250000);
    return 0;
}
"""


def run():
    images = {}
    for row in (OUT / "SHA256SUMS").read_text("ascii").splitlines():
        digest, filename = row.split("  ")
        if hashlib.sha256((OUT / filename).read_bytes()).hexdigest() != digest:
            raise ValueError(f"Hash mismatch: {filename}")
        for kind in ("first-install", "update"):
            if filename.startswith(f"navi-weact-{kind}-"):
                images[kind] = OUT / filename
    image = images["first-install"].read_bytes()
    app = images["update"].read_bytes()
    assert image[0x20000:0x20000 + len(app)] == app
    assert image[0x1a0000:0x321000] == b"\xff" * 0x181000
    pack = read_voice(image[0x800000:])
    assert pack == (OUT / "places.bin").read_bytes()
    names = validate_pack(pack)
    try:
        validate_pack(pack[:-1] + bytes([pack[-1] ^ 1]))
    except ValueError as e:
        assert "CRC" in str(e)
    else:
        raise AssertionError("Corrupt voice accepted")
    print("SHA-256 manifest, app position, empty secondary, LittleFS and bad CRC checks passed")
    u13t = ROOT / "apps/u13t-zephyr"
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        (work / "zephyr").mkdir()
        (work / "zephyr/device.h").write_text("struct device;\n", encoding="ascii")
        subprocess.run([sys.executable, u13t / "scripts/generate_gbk_table.py",
                        work / "u13t_gbk_table.inc"], check=True)
        # Compile the exact fixed-point transfer function without the I2S driver.
        player = (ROOT / "apps/navi-weact/src/player.c").read_text("utf-8")
        start = player.index("int16_t speech_sample(")
        end = player.index("\n}", start) + 2
        gain = work / "speech.c"
        gain.write_text("#include <stdint.h>\n" + player[start:end] + "\n", encoding="ascii")
        motor = work / "motor_test.c"
        motor.write_text(motor_simulation(), encoding="utf-8")
        sources = [u13t / "drivers/u13t_text.c", u13t / "drivers/u13t_protocol.c", gain, motor]
        if os.name == "nt":
            compiler = shutil.which("cl.exe")
            options = []
            if not compiler:
                base = Path(os.environ["ProgramFiles(x86)"])
                msvc = base / "Microsoft Visual Studio/2019/BuildTools/VC/Tools/MSVC/14.29.30133"
                sdk = base / "Windows Kits/10"
                compiler = msvc / "bin/Hostx64/x64/cl.exe"
                options += [f"/I{msvc}/include", f"/I{sdk}/Include/10.0.19041.0/ucrt"]
                os.environ["LIB"] = ";".join([str(msvc / "lib/x64"),
                    str(sdk / "Lib/10.0.19041.0/ucrt/x64"), str(sdk / "Lib/10.0.19041.0/um/x64")])
            command = [compiler, "/nologo", "/std:c11", "/LD", "/utf-8", "/I.", f"/I{u13t}/include",
                       *options, *sources, "/link", "/OUT:reader.dll", "/EXPORT:u13t_text_decode_block",
                       "/EXPORT:u13t_encode", "/EXPORT:u13t_decoder_push", "/EXPORT:speech_sample",
                       "/EXPORT:simulate_motor"]
        else:
            command = ["cc", "-std=c11", "-shared", "-fPIC", "-I.", f"-I{u13t}/include",
                       *sources, "-o", "reader.dll"]
        subprocess.run(command, cwd=work, check=True)
        lib = ct.CDLL(str(work / "reader.dll"))
        try:
            failure = lib.simulate_motor()
            assert failure == 0, f"Motor simulation failed on line {failure} of motor_test.c"
            print("Motor and place LED C checks passed: DRV8833 ramp, updates, timeout, KEY gestures, KEY and nFAULT stops, INA226 signed readings.")
            lib.speech_sample.argtypes = [ct.c_int16]
            lib.speech_sample.restype = ct.c_int16
            curve = [lib.speech_sample(i) for i in range(-32768, 32768)]
            assert curve == sorted(curve) and curve[32768] == 0
            assert curve[0] > -32768 and curve[-1] < 32767
            assert curve[1:32768] == [-v for v in curve[:32768:-1]]
            boosts = []
            for i in range(len(names)):
                offset, size = struct.unpack_from("<II", pack, 16 + i * 40 + 32)
                raw = array.array("h", pack[offset:offset + size])
                if sys.byteorder != "little":
                    raw.byteswap()
                before = sum(x*x for x in raw)
                after = sum(curve[x + 32768] ** 2 for x in raw)
                boosts.append(10 * math.log10(after / before))
            print(f"PCM gain over {len(names)} clips: {min(boosts):.2f}..{max(boosts):.2f} dB. "
                  f"All 65536 inputs monotone and bounded, peak {max(curve)}.")
            lib.u13t_encode.restype = ct.c_size_t
            lib.u13t_decoder_push.restype = ct.c_bool
            for name in names:
                raw = name.decode().encode("gbk")
                for pad in (b"\0", b"\xff"):
                    text = ct.create_string_buffer(25)
                    assert lib.u13t_text_decode_block(raw.ljust(16, pad), text) == len(name)
                    assert text.value == name
            assert lib.u13t_text_decode_block(b"\x81" + bytes(15), text) < 0
            for payload in (b"", b"\x01\x7f\x02", b"\x7f" * 123):
                wire = ct.create_string_buffer(300)
                n = lib.u13t_encode(0, 0x20, payload, len(payload), wire, len(wire))
                assert n == 5 + len(payload) + payload.count(b"\x7f")
                for valid in (False, True):
                    decoder, frame = ct.create_string_buffer(256), ct.create_string_buffer(128)
                    packet = bytearray(wire.raw[:n])
                    if not valid:
                        packet[-1] ^= 1
                    results = [lib.u13t_decoder_push(decoder, byte, frame) for byte in packet]
                    assert sum(results) == valid
                    if valid:
                        assert results[-1] and frame.raw[:3+len(payload)] == bytes((0, 0x20, len(payload))) + payload
            print(f"U13T C checks passed: {len(names)} names with 00/FF pads, invalid GBK, framing, escapes and bad checksum")
        finally:
            if os.name == "nt":
                import _ctypes
                _ctypes.FreeLibrary(lib._handle)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run without -O")
    run()
