"""Render the two deterministic camera feeds. Requires Pillow, ffmpeg and Arial on macOS."""
import json
from pathlib import Path
from subprocess import Popen, PIPE
import sys
from PIL import Image, ImageDraw, ImageFont

source, output = map(Path, sys.argv[1:])
runs = [json.loads((source / (name + '.json')).read_text()) for name in ('normal', 'framesOnly')]
W, H = 1280, 800
mint, amber, pale, dim = '#56e9c5', '#ffba70', '#f1f6fb', '#9eb4ca'
fonts = {}
def text(draw, position, content, size, fill=pale, bold=False, anchor='la'):
    key = (size, bold)
    if key not in fonts:
        face = 'Arial Bold' if bold else 'Arial'
        fonts[key] = ImageFont.truetype('/System/Library/Fonts/Supplemental/' + face + '.ttf', size)
    draw.text(position, content, font=fonts[key], fill=fill, anchor=anchor)

def camera(tick):
    canvas = Image.new('RGB', (1152,960), '#182839')
    d = ImageDraw.Draw(canvas)
    lines = tick['segments']
    def point(p):
        return round(p[0]*1152), round(p[1]*960)
    for line in lines:
        if line['kind'] == 'wall':
            a,b = point(line['a']), point(line['b'])
            if min(a[1],b[1]) > 480:
                d.polygon([a,b,(b[0],960),(a[0],960)], fill='#22394b')
            elif max(a[1],b[1]) < 480:
                d.polygon([a,b,(b[0],0),(a[0],0)], fill='#233648')
    door = [l for l in lines if l['kind']=='door']
    if door:
        d.polygon([point(l['a']) for l in door]+[point(door[-1]['b'])],fill='#2d4759')
    for l in lines:
        col, width = {'wall':('#7d95aa',3),'grid':('#405c71',2),'door':('#a0b6c4',4),
                      'edge':(mint,8),'opening':(amber,8)}[l['kind']]
        d.line([point(l['a']),point(l['b'])],fill=col,width=width)
    for x,y in [(576,480)]:
        d.ellipse((x-8,y-8,x+8,y+8),outline='#a8bed6',width=2)
    return canvas.resize((576,480),Image.Resampling.LANCZOS)

def render(i):
    img=Image.new('RGB',(W,H),'#0a1420')
    d=ImageDraw.Draw(img)
    text(d,(48,28),'PHOTOGRAPHAIR     /     SIMULATED CAMERA',15,mint,True)
    text(d,(46,57),'Same camera motion, different scanner response',36,pale,True)
    text(d,(1232,64),f'{i/20:04.1f} s',27,pale,True,'ra')
    for j, run in enumerate(runs):
        x=48+j*608
        tick=run['ticks'][i]
        started=tick['decision']=='started'
        failed=tick['decision'].startswith('timeout')
        color=mint if started else amber
        text(d,(x,121),['A    Normal startup','B    Missing startup callback'][j],21,pale,True)
        img.paste(camera(tick),(x,159))
        d.rounded_rectangle((x,159,x+575,638),radius=2,outline='#40586d',width=1)
        d.rounded_rectangle((x+15,174,x+193,204),radius=15,fill='#0a1420')
        d.ellipse((x+28,185,x+36,193),fill=mint if tick['input'].get('frameMS') else dim)
        text(d,(x+45,181),'Camera frames live' if tick['input'].get('frameMS') else 'Camera starting',15,pale,True)
        msg = ('Startup timed out' if failed else 'Waiting for RoomPlan') if not started else (
            'Door highlighted' if i>=80 else 'Wall edges highlighted' if i>=20 else 'RoomPlan started')
        text(d,(x,656),msg,23,color,True)
        text(d,(x,691),('No scan accepted' if failed else 'Scanner has not confirmed startup') if not started
             else 'Startup confirmed at 0.6 seconds',17,dim)
    d.rounded_rectangle((48,738,1232,743),radius=2,fill='#30485b')
    if i: d.rounded_rectangle((48,738,48+int(1184*i/220),743),radius=2,fill=mint)
    text(d,(48,761),'Synthetic room   /   4 × 3 m   /   Scripted wall and door observations',15,dim)
    text(d,(1232,761),'10 s startup limit',15,amber,True,'ra')
    return img

with Popen(['ffmpeg','-nostdin','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s','1280x800',
            '-r','20','-i','-','-an','-c:v','libx264','-threads','3','-preset','fast','-crf','17','-pix_fmt',
            'yuv420p','-movflags','+faststart',str(output)],stdin=PIPE) as proc:
    for i in range(221):
        frame=render(i)
        proc.stdin.write(frame.tobytes())
        if i==206: frame.save(output.with_suffix('.png'))
    proc.stdin.close()
    if proc.wait(): raise SystemExit('Video encoder failed')
