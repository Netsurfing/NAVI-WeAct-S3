"""NAVI S3 dedicated Windows bench. No automatic drive or image confirmation."""
import asyncio
import queue
import secrets
import threading
import time
import tkinter as tk
from tkinter import ttk, filedialog, messagebox
from pathlib import Path
from types import SimpleNamespace
from serial.tools import list_ports
import update

from s3_link import AP, Link, decode


class Bench:
    def __init__(self, root):
        self.root = root
        self.upgrading = False
        root.title('NAVI   /   ESP32-S3 服务站    1.0')
        root.geometry('970x690')
        root.minsize(945, 670)
        root.configure(bg='#eef3f8')
        root.option_add('*Font', '{Microsoft YaHei UI} 10')
        self.jobs, self.events = queue.Queue(), queue.Queue()
        self.link = None
        self.online = self.running = self.busy = self.legacy = False
        self.speed, self.volume = tk.IntVar(value=15), tk.IntVar(value=50)
        self.port = tk.StringVar()
        self.state = tk.StringVar(value='未连接')
        self.note = tk.StringVar(value='首次使用请通过 USB 连接。无线调试前，请先设置热点密码。')
        self.drive = tk.StringVar(value='输出  —')
        self.sensor = tk.StringVar(value='等待采样')
        self.audio = tk.StringVar(value='音量  —')
        self.path = tk.StringVar()
        self.metrics = [tk.StringVar(value='—') for _ in range(3)]
        self.progress = tk.IntVar()
        self.pending = None
        self.next_poll = 0
        self.last = None
        self.layout()
        root.update_idletasks()
        root.minsize(max(945, root.winfo_reqwidth()), max(670, root.winfo_reqheight()))
        self.refresh()
        threading.Thread(target=self.worker, daemon=True).start()
        root.protocol('WM_DELETE_WINDOW', self.quit)
        root.bind('<Escape>', lambda e: self.stop())
        root.after(35, self.pump)

    def layout(self):
        def panel(parent, side='top', bg='white', expand=False):
            frame = tk.Frame(parent, bg=bg, padx=14, pady=10)
            frame.pack(side=side, fill='both' if expand else 'x', expand=expand, padx=14, pady=5)
            return frame

        def label(frame, text, size=10, color='#263b55', side='left', bold=False):
            opt = {'textvariable': text} if isinstance(text, tk.Variable) else {'text': text}
            tk.Label(frame, **opt, bg=frame['bg'], fg=color, anchor='w',
                     font=('Microsoft YaHei UI', size, 'bold' if bold else 'normal')).pack(
                     side=side, padx=5, fill='x')

        def button(frame, text, fn, color='#e5edf6', side='left'):
            return tk.Button(frame, text=text, command=fn, bg=color, relief='flat',
                             fg='#18314d' if color == '#e5edf6' else 'white',
                             padx=12, pady=5, cursor='hand2').pack(side=side, padx=4)

        r = self.root
        top = panel(r, bg='#102943')
        label(top, 'NAVI   /   S3', 17, 'white', bold=True)
        label(top, 'WeAct ESP32-S3-B', 10, '#a6bed8')
        label(top, self.state, 11, '#52e1c1', 'right')
        con = panel(r)
        self.combo = ttk.Combobox(con, textvariable=self.port, state='readonly', width=17)
        self.combo.pack(side='left', padx=5)
        button(con, '刷新', self.refresh)
        button(con, '连接', self.connect, '#1166b3')
        button(con, '断开', self.disconnect)
        button(con, '设置热点密码', self.pair)
        label(con, '长按 KEY 2 秒开关热点', color='#61758e', side='right')
        meters = panel(r, bg='#e0ecf6')
        for name, var in zip(['母线电压   V', '总电流   A', '功率   W'], self.metrics):
            cell = panel(meters, 'left', '#e0ecf6', True)
            label(cell, name, 10, '#50637a', 'top')
            label(cell, var, 21, '#124d78', 'top', True)
        sense = panel(r)
        label(sense, 'INA226', bold=True)
        label(sense, self.sensor)
        self.res = ttk.Spinbox(sense, from_=1, to=1000, width=5)
        self.res.set('10')
        button(sense, '应用阻值', self.set_res, side='right')
        label(sense, 'mΩ', side='right')
        self.res.pack(side='right')
        label(sense, '分流电阻', side='right')
        motor = panel(r)
        label(motor, 'DRV8833', bold=True)
        label(motor, self.drive)
        tk.Scale(motor, from_=1, to=100, variable=self.speed, orient='horizontal',
                 length=255, bg='white', highlightthickness=0).pack(side='left')
        button(motor, '启动测试', self.start, '#067761')
        button(motor, '停止   Esc', self.stop, '#bf3649')
        media = panel(r)
        label(media, 'MAX98357A', bold=True)
        label(media, self.audio)
        tk.Scale(media, from_=0, to=100, variable=self.volume, orient='horizontal',
                 length=225, bg='white', highlightthickness=0).pack(side='left')
        button(media, '保存音量', lambda: self.action('volume %d' % self.volume.get()))
        button(media, '测试音 / 停止', lambda: self.action('tone'))
        fw = panel(r)
        label(fw, 'MCUboot', bold=True)
        button(fw, '选择签名 BIN', self.choose)
        tk.Label(fw, textvariable=self.path, width=30, anchor='w', bg='white').pack(side='left')
        button(fw, '确认版本', lambda: self.upgrade('confirm'), side='right')
        button(fw, '试运行升级', lambda: self.upgrade('test'), '#1166b3', 'right')
        button(fw, '查版本', lambda: self.upgrade('status'), side='right')
        ttk.Progressbar(r, maximum=100, variable=self.progress).pack(fill='x', padx=16)
        tk.Label(r, textvariable=self.note, wraplength=825, justify='left', anchor='w',
                 bg='#eef3f8', fg='#174668').pack(fill='x', padx=20, pady=8)
        label(r, '    KEY   短按检查 INA226    ·    双击测试音    ·    运行时按下停机    ·    Wi-Fi   NAVI-S3', 9, '#536980', 'top')

    def refresh(self):
        ports = [p.device for p in list_ports.comports() if (p.vid, p.pid) == (0x2fe3, 4)]
        self.combo['values'] = ports + ['Wi-Fi  /  NAVI-S3']
        self.combo.current(0)

    def submit(self, op, data=None):
        self.busy = True
        self.jobs.put((op, data))

    def connect(self):
        if not self.busy and not self.online:
            self.state.set('正在连接…')
            self.submit('connect', AP if self.port.get().startswith('Wi-Fi') else self.port.get())

    def disconnect(self):
        self.running = False
        self.pending = 'close' if self.online or self.busy else None

    def stop(self):
        self.running = False
        if self.online and not self.legacy:
            self.pending = 'stop'

    def quit(self):
        if self.busy and self.upgrading:
            return
        self.disconnect()
        if self.online or self.busy:
            self.root.after(100, self.quit)
        else:
            self.root.destroy()

    def action(self, cmd):
        if not self.online or self.legacy or self.running or self.pending or self.upgrading:
            self.note.set('请先连接新版固件并停机。')
            return
        self.pending = cmd

    def set_res(self):
        val = self.res.get()
        if val.isdecimal() and 1 <= int(val) <= 1000:
            self.action('shunt %d' % int(val))
        else:
            self.note.set('请输入 1 到 1000 mΩ。')

    def pair(self):
        if self.online and not self.legacy and self.last and not self.last.wifi and not self.running and not self.upgrading and not self.pending:
            if self.channel == AP:
                return
            key = secrets.token_hex(12)
            if messagebox.askokcancel('热点配对', '将替换板上热点密码，并将新密码复制到剪贴板。请妥善保存。\n\n' + key):
                self.root.clipboard_clear()
                self.root.clipboard_append(key)
                self.action('pair ' + key)
        else:
            self.note.set('请关闭热点，停机后用 USB 连接新版固件。')

    def start(self):
        if self.online and not self.legacy and not self.running and not self.pending and not self.upgrading and not (self.last and self.last.target):
            if messagebox.askyesno('启动电机', '请架空车轮并确认动力接线。以 %d%% 启动？' % self.speed.get()):
                self.action('start %d' % self.speed.get())

    def choose(self):
        if self.upgrading or self.running:
            return
        path = filedialog.askopenfilename(filetypes=[('WeAct 签名升级镜像', '*.bin')])
        if path:
            try:
                update.verified(Path(path))
                self.image = Path(path)
                self.path.set(self.image.name)
                self.note.set('板型、镜像长度、哈希和签名校验通过。')
            except Exception as exc:
                self.path.set('')
                self.note.set(str(exc))

    def upgrade(self, op):
        if not self.online or self.running or self.pending or self.upgrading or (self.last and self.last.target):
            self.note.set('请先连接并停止电机。')
            return
        if op != 'status':
            if not self.path.get():
                self.note.set('请选择签名升级 BIN。')
                return
            msg = '请断开电机动力。上传到备用槽并重启试运行？' if op == 'test' else '已验证新版正常，确认保留此版本？'
            if not messagebox.askokcancel('固件管理', msg):
                return
        self.progress.set(0)
        self.pending = (op, getattr(self, 'image', None))

    def worker(self):
        while True:
            op, data = self.jobs.get()
            try:
                result = None
                if op == 'connect':
                    self.link = Link(data)
                    if not self.link.legacy:
                        result = self.link.ask('status')
                elif op == 'close':
                    if not self.link.legacy:
                        self.link.ask('stop')
                    self.link.close()
                elif op == 'fw':
                    port = self.link.port
                    self.link.close()
                    args = SimpleNamespace(port=port, command=data[0], image=data[1])
                    asyncio.run(update.manage(args, lambda msg: self.events.put(('msg', msg, None))))
                else:
                    result = self.link.ask(data)
                self.events.put((op, data, result))
            except Exception as exc:
                if self.link:
                    self.link.close()
                self.events.put(('error', str(exc) or type(exc).__name__, None))

    def display(self, s):
        self.last = s
        self.state.set(f'{self.channel}   ·   {s.version}   ·   Wi-Fi {"开" if s.wifi else "关"}')
        for var, raw in zip(self.metrics, [s.mv, s.ma, s.mw]):
            var.set('—' if s.ina else f'{raw/1000:.3f}')
        status = ('量程溢出' if s.ina == -34 else '离线') if s.ina else ('ALERT' if s.alert else '在线')
        self.sensor.set(f'{status}   ·   {s.shunt} mΩ')
        self.drive.set(f'故障 {s.fault}' if s.fault else f'输出 {s.duty}%   目标 {s.target}%')
        self.audio.set(f'音量 {s.volume}%')
        if s.ap_error:
            self.note.set(f'热点错误 {s.ap_error}，请检查 USB 配对。')

    def pump(self):
        while not self.events.empty():
            op, data, s = self.events.get()
            if op == 'msg':
                if data.startswith('Upload'):
                    self.progress.set(int(data.split()[1][:-1]))
                if data.startswith('Active '):
                    data = data.replace('Active ', '当前版本 ').replace('confirmed=True', '已确认').replace('confirmed=False', '试运行中')
                elif data.startswith('Upload '):
                    data = data.replace('Upload ', '正在上传 ')
                elif data.startswith('Confirmed.'):
                    data = '版本已确认。'
                elif data.startswith('Already running'):
                    data = '开发板已运行该镜像。'
                elif 'Reboot requested' in data:
                    data = '已请求重启，试运行版本尚未确认。'
                self.note.set(data)
                continue
            self.busy = False
            if op in ('close', 'error', 'fw'):
                self.upgrading = False
                self.online = self.running = self.legacy = False
                self.pending = self.last = None
                self.state.set('未连接')
                for v in self.metrics:
                    v.set('—')
                self.drive.set('输出  —')
                self.sensor.set('等待采样')
                self.audio.set('音量  —')
                if op == 'error':
                    self.note.set('通信中断或操作失败，请检查连接后重连。' + data)
                elif op == 'fw' and data[0] == 'test':
                    self.note.set(self.note.get() + '   重连核验后再确认版本。')
                continue
            if op == 'connect':
                self.channel = data
                self.online = True
                self.legacy = s is None
                self.note.set('已连接，可通过 USB 试运行新版。' if self.legacy else '连接成功。')
                if self.legacy:
                    self.state.set('USB   ·   1.0.9+6   ·   仅升级')
                else:
                    self.volume.set(s.volume)
            if s:
                self.display(s)
                if s.rc:
                    self.running = False
                    self.note.set(f'指令被拒绝，错误码 {s.rc}。请检查按键、驱动故障及运行状态。')
                elif op == 'cmd':
                    if data.startswith(('start ', 'keep ')):
                        self.running = bool(s.target) and self.pending is None
                    elif data == 'stop':
                        self.running = False
                    elif data.startswith('pair '):
                        self.note.set('已配对，密码已复制。长按 KEY 开启热点，电脑连接 NAVI-S3 后切换至 Wi-Fi。')
                    elif data != 'status':
                        self.note.set('操作完成。')
            self.next_poll = time.monotonic() + .28
        if self.online and not self.busy:
            task, self.pending = self.pending, None
            if task == 'close':
                self.submit('close')
            elif isinstance(task, tuple):
                self.upgrading = True
                self.state.set('升级管理中')
                self.submit('fw', task)
            elif task:
                self.submit('cmd', task)
            elif not self.legacy and time.monotonic() >= self.next_poll:
                self.submit('cmd', f'keep {self.speed.get()}' if self.running else 'status')
        self.root.after(35, self.pump)


if __name__ == '__main__':
    window = tk.Tk()
    app = Bench(window)
    import sys
    if len(sys.argv) == 3 and sys.argv[1] == '--check':
        window.withdraw()
        window.update_idletasks()
        update.verified(Path(sys.argv[2]))
        app.channel = AP
        app.display(decode(b'S3 1.0.9+7 0 0 0 0 0 7400 1000 7400 0 10 50 1 0 ab END'))
        window.update_idletasks()
        if app.metrics[0].get() != '7.400':
            raise RuntimeError('Telemetry display failed')
        window.destroy()
    else:
        window.mainloop()
