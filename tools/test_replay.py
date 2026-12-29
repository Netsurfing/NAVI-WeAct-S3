"""Host-only test. Run in an MSVC x64 developer prompt. No device access."""
from pathlib import Path
import subprocess
import tempfile

src = Path(__file__).resolve().parents[1] / 'apps/navi-weact/src'
motor = (src / 'motor.c').read_text(encoding='utf8')
link = (src / 'link.c').read_text(encoding='utf8')
stubs = r"""
#include <assert.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#ifndef ENODATA
#define ENODATA 61
#endif
#define ARRAY_SIZE(a) (sizeof(a)/sizeof(a[0]))
#define MIN(a,b) ((a)<(b)?(a):(b))
#define LOG_INF(...) ((void)0)
#define atomic_t int
#define atomic_set(a,b) (*(a)=(b))
#define k_mutex_lock(...)
#define k_mutex_unlock(...)
#define store_drive(x) 0
#define write_guard(x,start) 0
#define write_voltage(x) 0
static int64_t fake_ms;
#define k_uptime_get() fake_ms
static int run, key, awake, fault;
#define gpio_pin_get_dt(x) (*(x))
#define gpio_pin_set_dt(x,v) (*(x)=(v),0)
struct pwm {int period, pulse;} drive={100},back={100};
static int pwm_set_pulse_dt(struct pwm *p,int v){p->pulse=v;return 0;}
extern int updating;
#define debug_audio(x) 0
#define admin_allowed() false
static uint32_t challenge, challenge_peer, replay_peer;
static int64_t expires;
static bool ap_enabled;
#define radio_active() ap_enabled
#define radio_command(x) 0
static int marker, storage_error, booting, queued, radio_error;
struct fs_dirent {int unused;};
struct fs_file_t {int unused;};
struct radio_request {int action;};
#define RADIO_FINISH_OFF 1
#define places_mounted() (!storage_error)
#define fs_stat(path,entry) (marker ? 0 : -ENOENT)
#define fs_file_t_init(f) ((void)0)
#define fs_open(f,path,flags) (marker=1,0)
#define fs_close(f) 0
#define fs_unlink(path) (marker ? (marker=0,0) : -ENOENT)
#define k_msgq_put(q,r,t) (queued=(r)->action,0)
#define PSK_MAX_LEN 64
#define replace_pin(...) 0
#define atomic_clear(...) 0
#define passphrase_decode(...) -1
#define sys_rand32_get() 1
#define ina_shunt(x) 0
#define place_led_command(x) 0
struct reading {int mv,ma,mw,alert,shunt,error;};
static struct reading ina_reading(void){return (struct reading){0};}
#define place_led_status(t,p,o) (*(t)=*(p)=*(o)=0)
#define APP_VERSION_STRING "1.1.3"
#define snprintk snprintf
#define atomic_get(x) (*(x))
struct shell {int unused;};
#define shell_print(...) ((void)0)
"""
tests = r"""
static int usb(char *op,char *arg){
    char *args[]={"s3",op,arg};
    return command(NULL,*arg?3:2,args);
}
static void advance(int n){while(n--){fake_ms++;motor_sample(4000,0);}}
int main(void){
    ready=true;
    configure_guard(3000001,0);
    advance(120);
    assert(usb("replay","")==-ENODATA);
    char response[256];
#define BLE(peer,op,arg) dispatch(op,arg,peer,response,sizeof response)
    assert(!BLE(1,"status",""));
    assert(strstr(response,"T 3001 R 0 B "));
    assert(usb("levels","0300003000001")<0);
    assert(usb("levels","0300003900601")<0);
    assert(!usb("levels","0300003900001") && start_mv==3900 && limit_mv==3000);
    assert(!BLE(1,"levels","0300003800001") && start_mv==3800);
    assert(strstr(response,"T 3800 R 0 B "));
    advance(120);
    assert(BLE(1,"replay","1")<0 && !awake);
    ap_enabled=true;
    assert(!load_radio_policy() && !persist_off);
    assert(!BLE(1,"radio","off") && queued && reserved && !marker);
    queued=0; motor_release_update();
    assert(!BLE(1,"radio","disable") && queued && reserved && marker);
    queued=0; motor_release_update();
    persist_off=0;
    assert(!load_radio_policy() && persist_off);
    storage_error=1;
    assert(BLE(1,"radio","auto")==-EIO && persist_off && !reserved);
    storage_error=0;
    assert(!BLE(1,"radio","auto") && !marker && !reserved);
    assert(!load_radio_policy() && !persist_off);
    assert(!BLE(1,"status",""));
    assert(BLE(1,"replay","1")==-ENODATA);
    assert(!challenge && !awake);
    assert(!usb("start","2"));
    assert(BLE(1,"radio","disable")==-EBUSY && !marker);
    advance(60);
    assert(drive.pulse==2);
    assert(!usb("keep","3"));
    advance(20);
    assert(!usb("stop",""));
    assert(valid_trace && count==5 && trace[4].end_ms==80);
    assert(usb("replay","")==-EBUSY);
    advance(800);
    char out[256];
    assert(dispatch("replay","",true,out,sizeof out)<0);
    assert(usb("replay","1")<0);
    assert(!usb("replay",""));
    assert(back.pulse==3 && !drive.pulse && target==3);
    assert(usb("keep","99")<0 && usb("replay","")<0);
    assert(!usb("renew",""));
    advance(18);assert(back.pulse==3);
    advance(1);assert(back.pulse==2 && target==3);
    advance(1);assert(back.pulse==2 && target==2);
    advance(20);assert(back.pulse==1);
    advance(20);assert(!back.pulse && playing);
    advance(20);assert(!awake && !playing && !reverse && valid_trace);
    advance(800);assert(!usb("replay",""));
    assert(!usb("stop","") && !awake && valid_trace);
    advance(800);assert(!usb("replay",""));
    motor_sample(3050,0);assert(!awake && failed==-ERANGE && valid_trace);
    advance(800);assert(!usb("replay",""));
    key=1;advance(1);key=0;assert(!awake && failed==-ECANCELED);
    advance(800);assert(!usb("dir","1"));assert(!usb("start","5"));
    advance(1000);assert(!usb("keep","5"));advance(1000);
    assert(!usb("stop",""));advance(800);
    assert(!usb("replay","") && drive.pulse==5);
    advance(1500);assert(!awake && failed==-ETIMEDOUT && reverse);
    advance(800);assert(!usb("replay",""));advance(1100);
    assert(!usb("renew",""));advance(900);assert(!awake && !failed);
    advance(800);
    assert(!BLE(1,"status",""));advance(1000);
    assert(BLE(1,"replay","1")<0 && !awake);
    assert(!BLE(1,"status",""));
    assert(BLE(2,"replay","1")<0);
    assert(BLE(1,"replay","0")<0 && BLE(1,"replay","1x")<0);
    assert(BLE(1,"replay","000000001")<0);
    assert(!BLE(1,"replay","1") && playing && drive.pulse==5);
    assert(BLE(1,"replay","1")<0 && BLE(1,"keep","100")<0);
    advance(1000);
    assert(usb("renew","")<0 && BLE(2,"renew","1")<0);
    assert(BLE(1,"renew","2")<0 && BLE(1,"renew","")<0);
    advance(500);assert(!awake && failed==-ETIMEDOUT);
    assert(BLE(1,"renew","1")<0 && !awake);
    advance(800);assert(!BLE(1,"status",""));assert(!BLE(1,"replay","1"));
    advance(1000);assert(!BLE(1,"renew","1"));
    advance(999);assert(playing);advance(1);assert(!playing && !awake && !failed);
    advance(800);assert(!BLE(1,"status",""));assert(!BLE(1,"replay","1"));
    assert(!BLE(2,"stop","") && !awake);
    advance(800);assert(!usb("replay",""));assert(BLE(1,"renew","1")<0);
    assert(!usb("stop",""));
    advance(800);assert(!usb("start","3"));
    for(int i=0;i<520;i++){advance(1);assert(!usb("keep",i%2?"3":"4"));}
    assert(!usb("stop",""));advance(800);assert(usb("replay","")==-ENODATA);
    saved_speed=10;run=0;
    for(int i=0;i<4;i++)poll_run(0);
    run=1;for(int i=0;i<4;i++)poll_run(0);
    assert(physical && target==10);advance(80);
    run=0;advance(1);assert(valid_trace && !awake);
    advance(800);assert(!usb("replay",""));fault=1;advance(1);
    assert(!awake && failed==-EIO);fault=0;advance(800);
    assert(!usb("replay",""));fake_ms+=41;tick(fake_ms);
    assert(!awake && failed==-ETIMEDOUT);advance(800);
    debug_mode=true;key=1;jogging=start_locked(50,fake_ms,false)==0;
    advance(70);key=0;advance(1);assert(brake_until && valid_trace);
    advance(300);assert(!awake && !brake_until);
    debug_mode=false;advance(500);assert(!usb("replay",""));
    advance(71);assert(!awake && !playing);
    puts("PASS: BLE challenge/session, USB dispatch, PWM timeline, guards, renew, timeout, overflow");
}
"""
code = (stubs + motor[motor.index('static bool ready'):motor.index('/* KEY gestures')]
        + link[link.index('static atomic_t persist_off'):link.index('static atomic_t booting')]
        + link[link.index('static int radio_policy('):link.index('/* USB/USB-shell entry.')]
        + link[link.index('static int dispatch(',link.index('static int radio_command')):link.index('SHELL_CMD_ARG_REGISTER(s3')]
        + tests)
with tempfile.TemporaryDirectory() as folder:
    Path(folder, 'test.c').write_text(code, encoding='utf8')
    subprocess.run(['cl', '/nologo', '/std:c11', '/utf-8', 'test.c'], cwd=folder, check=True)
    subprocess.run([str(Path(folder, 'test.exe'))], cwd=folder, check=True)
