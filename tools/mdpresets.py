#!/usr/bin/env python3
"""Generate src/mdpresets.inc: the presets for the MilkDrop-style mode (F3).

Each preset is a set of base parameter values plus "modulators" that add
  amount * source
to one parameter every frame. Sources:
  sin   sin(time*freq + phase)
  bass  bass - 1   (bass/mid/treb hover around 1.0, like MilkDrop's)
  mid   mid - 1
  treb  treb - 1
  bsin  sin(time*freq + phase) * bass
The parameter names follow MilkDrop's preset variables where one exists.
"""
import os

PARAMS = ['zoom', 'zoomexp', 'rot', 'warp', 'cx', 'cy', 'dx', 'dy', 'sx', 'sy',
          'decay', 'wave_r', 'wave_g', 'wave_b', 'wave_scale', 'wave_mystery',
          'wave_x', 'wave_y', 'warp_speed', 'warp_scale', 'ripple_amp',
          'ripple_freq', 'ripple_speed', 'vortex', 'echo_alpha', 'echo_zoom',
          'gamma', 'darken_center', 'border', 'wave_alpha']
DEFAULT = dict(zoom=1.0, zoomexp=1.0, rot=0.0, warp=1.0, cx=0.5, cy=0.5, dx=0.0,
               dy=0.0, sx=1.0, sy=1.0, decay=0.98, wave_r=1.0, wave_g=1.0,
               wave_b=1.0, wave_scale=1.0, wave_mystery=0.0, wave_x=0.5,
               wave_y=0.5, warp_speed=1.0, warp_scale=1.0, ripple_amp=0.0,
               ripple_freq=0.0, ripple_speed=0.0, vortex=0.0, echo_alpha=0.0,
               echo_zoom=1.0, gamma=1.0, darken_center=0.0, border=0.0,
               wave_alpha=0.8)
SRC = dict(sin=0, bass=1, mid=2, treb=3, bsin=4)
# flags
DOTS, THICK, INVERT, ECHO_FLIPX, ECHO_FLIPY = 1, 2, 4, 16, 32

def rgb_cycle(speed, offs=0.0, depth=0.5):
    return [('wave_r', 'sin', depth, speed * 1.13, offs),
            ('wave_g', 'sin', depth, speed * 1.23, offs + 2.1),
            ('wave_b', 'sin', depth, speed * 1.37, offs + 4.2)]

PRESETS = [
  dict(name='TUNNEL FLUX', mode=0, flags=THICK,
       p=dict(zoom=1.035, rot=0.0, warp=0.6, decay=0.97, wave_r=0.5, wave_g=0.5,
              wave_b=0.5, wave_scale=1.1, darken_center=1),
       m=[('zoom', 'bass', 0.05, 0, 0), ('rot', 'sin', 0.03, 0.31, 0),
          ('wave_mystery', 'sin', 0.15, 0.4, 0)] + rgb_cycle(0.6)),
  dict(name='LIQUID SPIRAL', mode=1, flags=0,
       p=dict(zoom=0.985, rot=0.06, vortex=0.12, warp=1.6, decay=0.98,
              wave_r=0.4, wave_g=0.6, wave_b=0.6, wave_scale=1.0),
       m=[('rot', 'sin', 0.05, 0.17, 1), ('vortex', 'mid', 0.15, 0, 0),
          ('warp', 'treb', 1.0, 0, 0)] + rgb_cycle(0.4, 1.0)),
  dict(name='RISING EMBERS', mode=6, flags=THICK,
       p=dict(dy=-0.007, warp=2.2, warp_speed=1.6, decay=0.955, wave_r=1.0,
              wave_g=0.55, wave_b=0.15, wave_y=0.82, wave_scale=0.8,
              wave_alpha=0.9),
       m=[('dx', 'sin', 0.003, 0.5, 0), ('dy', 'bass', -0.006, 0, 0),
          ('wave_g', 'sin', 0.2, 0.7, 0)]),
  dict(name='KALEIDO ECHO', mode=5, flags=THICK | ECHO_FLIPX | ECHO_FLIPY,
       p=dict(zoom=1.02, rot=0.025, decay=0.975, echo_alpha=0.5, echo_zoom=1.0,
              wave_scale=1.4, warp=0.8),
       m=[('rot', 'bass', 0.04, 0, 0), ('zoom', 'sin', 0.015, 0.27, 0)]
         + rgb_cycle(0.9)),
  dict(name='RIPPLE POND', mode=0, flags=0,
       p=dict(zoom=1.0, decay=0.975, ripple_amp=0.035, ripple_freq=22.0,
              ripple_speed=4.0, wave_r=0.3, wave_g=0.7, wave_b=1.0,
              wave_scale=0.5, warp=0.3, darken_center=1),
       m=[('ripple_amp', 'bass', 0.04, 0, 0), ('wave_g', 'sin', 0.3, 0.5, 0)]),
  dict(name='HYPERSPACE', mode=2, flags=DOTS | THICK,
       p=dict(zoom=1.09, zoomexp=2.2, decay=0.94, warp=0.2, wave_scale=1.6,
              wave_alpha=1.0),
       m=[('zoom', 'bass', 0.08, 0, 0), ('rot', 'sin', 0.02, 0.13, 0),
          ('cx', 'sin', 0.08, 0.21, 0), ('cy', 'sin', 0.06, 0.17, 1)]
         + rgb_cycle(1.2, 0.0, 0.45)),
  dict(name='SMOKE DRIFT', mode=4, flags=0,
       p=dict(zoom=1.005, warp=3.2, warp_scale=2.2, warp_speed=0.7,
              decay=0.985, gamma=1.8, wave_r=0.6, wave_g=0.6, wave_b=0.7,
              wave_y=0.5, wave_scale=1.2, wave_alpha=0.6),
       m=[('dx', 'sin', 0.004, 0.23, 0), ('dy', 'sin', 0.003, 0.19, 2),
          ('warp', 'treb', 1.5, 0, 0)] + rgb_cycle(0.25, 0.0, 0.35)),
  dict(name='SPECTRUM WALL', mode=8, flags=THICK,
       p=dict(zoom=0.995, sy=1.012, dy=0.0035, decay=0.97, wave_y=0.95,
              wave_scale=1.0, warp=0.4, wave_alpha=1.0),
       m=[('sx', 'sin', 0.006, 0.3, 0)] + rgb_cycle(0.5)),
  dict(name='VORTEX DRAIN', mode=7, flags=0,
       p=dict(zoom=0.94, vortex=0.25, rot=-0.04, decay=0.97, wave_scale=0.9,
              warp=0.6, border=0.015),
       m=[('vortex', 'bass', 0.2, 0, 0), ('wave_mystery', 'sin', 0.5, 0.11, 0)]
         + rgb_cycle(0.7, 3.0)),
  dict(name='PLASMA BLOOM', mode=1, flags=THICK,
       p=dict(zoom=1.012, warp=2.6, decay=0.99, gamma=2.2, echo_alpha=0.33,
              echo_zoom=2.0, wave_scale=0.8, wave_alpha=0.5),
       m=[('warp', 'treb', 1.5, 0, 0), ('echo_zoom', 'sin', 0.6, 0.15, 0)]
         + rgb_cycle(0.35, 1.5)),
  dict(name='SHATTER GRID', mode=5, flags=0,
       p=dict(sx=1.025, sy=0.98, decay=0.96, wave_scale=1.8, border=0.02,
              warp=0.5),
       m=[('sx', 'sin', 0.03, 0.41, 0), ('sy', 'sin', 0.03, 0.37, 2),
          ('rot', 'bsin', 0.03, 0.9, 0)] + rgb_cycle(1.0)),
  dict(name='SOLAR FLARE', mode=0, flags=THICK | ECHO_FLIPY,
       p=dict(zoom=1.05, decay=0.965, wave_r=1.0, wave_g=0.6, wave_b=0.2,
              wave_scale=1.3, ripple_amp=0.02, ripple_freq=12.0,
              ripple_speed=2.0, echo_alpha=0.25, echo_zoom=1.3,
              darken_center=1),
       m=[('cx', 'sin', 0.12, 0.19, 0), ('cy', 'sin', 0.1, 0.23, 1),
          ('wave_x', 'sin', 0.15, 0.19, 0), ('wave_y', 'sin', 0.12, 0.23, 1),
          ('zoom', 'bass', 0.06, 0, 0), ('wave_g', 'sin', 0.25, 0.9, 0)]),
]

def f(v):
    return repr(float(v))

out = ['; generated by tools/mdpresets.py - do not edit', '']
for i, n in enumerate(PARAMS):
    out.append('P_%s = %d' % (n.upper(), i))
out += ['NPARAMS = %d' % len(PARAMS), 'MD_NPRESETS = %d' % len(PRESETS),
        'MDF_DOTS = %d' % DOTS, 'MDF_THICK = %d' % THICK,
        'MDF_INVERT = %d' % INVERT, 'MDF_FLIPX = %d' % ECHO_FLIPX,
        'MDF_FLIPY = %d' % ECHO_FLIPY, '', 'align 8', 'md_presets:']
for i in range(len(PRESETS)):
    out.append('        dq      mdp_%d' % i)
for i, p in enumerate(PRESETS):
    vals = dict(DEFAULT); vals.update(p['p'])
    assert set(p['p']) <= set(PARAMS), p['name']
    out.append('align 8')
    out.append('mdp_%d:  dq      mdp_name_%d' % (i, i))
    out.append('        db      %d, %d, 0, 0, 0, 0, 0, 0' % (p['mode'], p['flags']))
    for k in range(0, len(PARAMS), 6):
        out.append('        dd      ' + ', '.join(f(vals[n]) for n in PARAMS[k:k+6]))
    for (par, src, amt, freq, ph) in p['m']:
        assert par in PARAMS, par
        out.append('        db      %d, %d, 0, 0' % (PARAMS.index(par), SRC[src]))
        out.append('        dd      %s, %s, %s' % (f(amt), f(freq), f(ph)))
    out.append('        db      255, 0, 0, 0')
for i, p in enumerate(PRESETS):
    out.append("mdp_name_%d db '%s',0" % (i, p['name']))

dst = os.path.join(os.path.dirname(__file__), '..', 'src', 'mdpresets.inc')
open(dst, 'w').write('\n'.join(out) + '\n')
print('wrote', dst, len(PRESETS), 'presets')
