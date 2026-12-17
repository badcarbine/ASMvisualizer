#!/usr/bin/env python3
"""Boot in QEMU, switch to the MilkDrop mode (F3), play notes and screenshot
every preset. Usage: tools/qemu_md_test.py OUTDIR"""
import os, socket, subprocess, sys, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else 'shots_md')
os.makedirs(out, exist_ok=True)
sock = os.path.join(root, 'build', 'mon.sock')
if os.path.exists(sock):
    os.remove(sock)
env = dict(os.environ, AUDIO='wav', HEADLESS='1')
log = open(os.path.join(out, 'qemu.log'), 'w')
p = subprocess.Popen([os.path.join(root, 'run-qemu.sh')], env=env, stdout=log, stderr=log)
for _ in range(100):
    if os.path.exists(sock):
        break
    time.sleep(0.1)
s = socket.socket(socket.AF_UNIX)
s.connect(sock)
s.settimeout(0.5)
def cmd(c):
    s.sendall((c + '\n').encode())
    time.sleep(0.2)
    try:
        while s.recv(65536):
            pass
    except socket.timeout:
        pass
def shot(name):
    cmd('screendump %s' % os.path.join(out, name + '.ppm'))
time.sleep(float(os.environ.get('BOOT_WAIT', '25')))
cmd('sendkey f3 100'); time.sleep(1)
cmd('sendkey ret 100'); time.sleep(0.5)          # hold the preset (no auto-cycle)
notes = 'zxcvbnmqwertyu'
for i, k in enumerate('1234567890'):
    cmd('sendkey %s 100' % k)
    for j in range(8):                           # let it develop for a few seconds
        cmd('sendkey %s 600' % notes[(i + j) % len(notes)])
        time.sleep(0.25)
    shot('md_%02d' % (i + 1))
for i in (11, 12):
    cmd('sendkey right 100')
    for j in range(8):
        cmd('sendkey %s 600' % notes[(i + j) % len(notes)])
        time.sleep(0.25)
    shot('md_%02d' % i)
cmd('quit')
p.wait(timeout=20)
