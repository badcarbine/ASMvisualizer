#!/usr/bin/env python3
"""Headless smoke test: boot the disk image in QEMU, press keys, take screenshots, record audio.
Usage: tools/qemu_test.py OUTDIR"""
import os, socket, subprocess, sys, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else 'shots')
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
def key(k, hold=200, wait=0.4):
    cmd('sendkey %s %d' % (k, hold))
    time.sleep(wait)
boot = float(os.environ.get('BOOT_WAIT', '25'))
time.sleep(boot)
shot('01_synth')
for k in ['z', 'x', 'c', 'v', 'b', 'n', 'm', 'q', 'w', 'e']:
    key(k, 150, 0.15)
key('7')                        # organ
cmd('sendkey z 1500'); cmd('sendkey c 1500'); time.sleep(0.3)
shot('02_chord')
time.sleep(1.5)
key('1')                        # pulse 12%
for k in ['q', 'w', 'e', 'r']:
    key(k, 200, 0.25)
key('f2')
key('tab'); key('tab')          # SYNTH only (QEMU's mic is silent; the default MIC + SYNTH works too)
key('6')                        # FM piano for the chord shots
for i, k in enumerate(['1', '2', '3', '4', '5', '6', '7', '8', '9', '0']):
    key(k, 100, 0.2)
    # play something while each pattern is on screen
    cmd('sendkey %s 1400' % 'zxcvbnmqwe'[i]); time.sleep(0.5)
    shot('vis_%02d' % (i + 1))
key('f1')
cmd('sendkey e 1500'); time.sleep(0.5); shot('03_keylit')
time.sleep(1.2)
key('tab'); shot('04_layout_scale')
key('tab'); shot('05_layout_iso')
cmd('quit')
p.wait(timeout=20)
print('done', out)
