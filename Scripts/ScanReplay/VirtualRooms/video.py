"""Render a diagnostic movie from the saved ray casts and independently fitted plans."""
from pathlib import Path
import json, math, subprocess, sys
from PIL import Image, ImageDraw, ImageFont, ImageChops

root = Path(sys.argv[1])
out = Path(sys.argv[2])
clips = [
    ('Studio-clear','Clear sweep','Both objects and all four walls are recovered.'),
    ('Studio-dim','Dim light','Two boxes in this run. In another dim sweep, one cabinet still split.'),
    ('Gallery-blur','Motion blur','The long room remains intact with fewer, noisier points.'),
    ('Studio-tracking','Tracking lost','34 of 48 poses were dropped. The app now flags this partial plan.'),
    ('Alcove-clear','Hidden recess','The outline cuts through the recess. The app now flags a weak wall.'),
    ('Alcove-approach','Second path','Moving right exposes the missing wall and restores the recess.'),
]
bg, panel, ink, muted = '#0a1522','#132536','#f3f7fa','#a4bbcc'
green, orange, blue = '#52e6be','#ffb569','#91bbfb'
fonts = {}
def text(d,x,y,t,size=18,color=ink,bold=False,anchor='la'):
    if (size,bold) not in fonts:
        name='Arial Bold' if bold else 'Arial'
        fonts[size,bold]=ImageFont.truetype('/System/Library/Fonts/Supplemental/'+name+'.ttf',size)
    d.text((x,y),t,font=fonts[size,bold],fill=color,anchor=anchor)
def movie():
    for num,(stem,title,caption) in enumerate(clips):
        r=json.loads((root/(stem+'.json')).read_text())
        if stem == 'Studio-dim' and len(r['boxes']) != 2:
            caption='One cabinet splits into two boxes. The area still looks right.'
        w,h=map(max,zip(*r['outline']))
        scale=min(458/w,337/h)
        def xy(p):
            return (round(958+(p[0]-w/2)*scale),round(356-(p[1]-h/2)*scale))
        def points(seq):return [xy(p) for p in seq]
        def polygon(d,poly,fill=None,line=None,width=1):
            d.polygon(points(poly),fill=fill,outline=line,width=width)
        base=Image.new('RGB',(1280,800),bg)
        d=ImageDraw.Draw(base)
        text(d,40,25,'PHOTOGRAPHAIR    /    VIRTUAL ROOM TESTS',16,green,True)
        text(d,40,56,f"{r['room']}   /   {title}",34,ink,True)
        text(d,1238,33,f"{num+1:02d}   /   06",19,muted,True,'ra')
        text(d,40,112,'SYNTHETIC CAMERA    /    SIMULATED POINTS',15,muted,True)
        text(d,704,112,'FLOOR PLAN    /    FINAL FIT',15,muted,True)
        d.rounded_rectangle((704,143,1240,623),14,fill=panel)
        for j in range(4):
            x=719+128*j
            d.line((x,584,x+21,584),fill=[ink,green,orange,blue][j],width=4)
            text(d,x+28,574,['Reference','Fitted walls','Furniture','Openings'][j],15)
        polygon(d,r['outline'],'#20394c',ink,6)
        for x1,y1,x2,y2,z in r['furniture']:
            polygon(d,[(x1,y1),(x1,y2),(x2,y2),(x2,y1)],'#424347',ink,1)
        dots=Image.new('RGBA',base.size,(0,0,0,0))
        pen=ImageDraw.Draw(dots)
        status=orange if r.get('warning') or len(r['boxes'])!=len(r['furniture']) else green
        text(d,40,648,caption,23,status,True)
        values=[('KNOWN AREA',f"{r['area']:.2f} m²"),('ESTIMATED AREA',f"{r['estimate']:.2f} m²"),
                ('PLAN OVERLAP',f"{r['overlap']:.1%}"),('MAX WALL ERROR',f"{r['wallError']*100:.1f} cm"),
                ('BOXES / OBJECTS',f"{len(r['boxes'])} / {len(r['furniture'])}")]
        for j,(k,v) in enumerate(values):
            x=40+j*247
            text(d,x,702,k,14,muted,True)
            text(d,x,726,v,25,ink,True)
        last=0
        with (root/(stem+'.rgb')).open('rb') as f:
            for i in range(124):
                k=min(i//2,47)
                if i<96:
                    pic=Image.frombytes('RGB',(512,384),f.read(512*384*3))
                    if r['condition']=='blur':
                        mixed=pic
                        for n in range(1,10):
                            mixed=Image.blend(mixed,pic.transform(pic.size,Image.Transform.AFFINE,(1,0,(-1)**n*((n+1)//2),0,1,0)),1/(n+1))
                        pic=mixed
                    pic=pic.resize((640,480),Image.Resampling.BICUBIC)
                img=base.copy()
                img.paste(pic,(40,143))
                end=r['counts'][k]
                for p in r['points'][last:end:2]:
                    if 0.15<p[2]<2.5: pen.point(xy(p),fill=(120,183,231,145))
                last=end
                img.paste(dots,(0,0),dots)
                d=ImageDraw.Draw(img)
                for line in r['walls']:d.line(points(line),fill=green,width=3)
                for box in r['boxes']:polygon(d,box,None,orange,3)
                for line in r['openings']:d.line(points(line),fill=blue,width=6)
                for j in range(1,k+1):
                    if r['accepted'][j] and r['accepted'][j-1]:
                        d.line([xy(r['path'][j-1]['eye']),xy(r['path'][j]['eye'])],fill=blue,width=2)
                p=r['path'][k]
                a,b=xy(p['eye'])
                u,v=p['front'][:2]
                ok=r['accepted'][k]
                col=blue if ok else orange
                d.polygon([(a,b),(a+24*u+11*v,b-24*v+11*u),(a+24*u-11*v,b-24*v-11*u)],fill=col)
                d.ellipse((a-5,b-5,a+5,b+5),fill=ink)
                d.rounded_rectangle((54,157,265,189),9,fill=bg)
                text(d,66,164,('Pose recorded' if ok else 'Tracking lost')+f'    {k+1:02d} / 48',16,green if ok else orange,True)
                text(d,728,160,f'{end:,} points',16,muted,True)
                d.rectangle((40,777,1240,780),fill=panel)
                d.rectangle((40,777,40+int(1200*(num*124+i+1)/(len(clips)*124)),780),fill=green)
                if i==92: img.save(root/(stem+'.png'))
                yield img.tobytes()
with subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s','1280x800','-r','20',
                        '-i','-','-an','-c:v','libx264','-threads','3','-preset','fast','-crf','17','-pix_fmt','yuv420p',
                        '-movflags','+faststart',str(out)],stdin=subprocess.PIPE) as proc:
    for data in movie():proc.stdin.write(data)
    proc.stdin.close()
    if proc.wait():sys.exit('Video encoding failed')
