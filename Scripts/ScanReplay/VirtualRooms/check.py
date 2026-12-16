"""Bound regressions for virtual rooms. No camera, credentials, network or third-party modules."""
import csv
import json
import math
from pathlib import Path
import sys

folder = Path(sys.argv[1])
rows = json.loads((folder/'results.json').read_text())
expected = {(room,mode,seed) for room in ('Studio','Gallery','Alcove')
            for mode in ('clear','dim','blur','tracking','interrupted','approach')
            if mode!='approach' or room=='Alcove' for seed in (17,61,103)}
failures = []
def check(value, message):
    if not value:
        failures.append(message)

check(len(rows)==len(expected) and {(r['room'],r['condition'],r['seed']) for r in rows}==expected, 'Incomplete run matrix')
out = []
for r in rows:
    label = f"{r['room']} {r['condition']} {r['seed']}"
    mode = r['condition']
    area = r.get('estimate')
    known = {'Studio':12,'Gallery':14.4,'Alcove':20.52}[r['room']]
    check(abs(known-r['area'])<1e-6, label+' invalid reference')
    failed = area is None
    warning = bool(r.get('warning'))
    accurate = (not failed and abs(area/known-1)<=.03 and r['overlap']>=.95
                and r.get('wallError', math.inf)<=.15)
    if mode=='interrupted':
        check(failed and 'too few' in r.get('failure',''),label+' should reject a seven-frame scan')
    elif mode=='tracking':
        check(failed or warning or accurate,label+' silently accepted incomplete geometry')
    elif r['room']=='Alcove' and mode!='approach':
        check(not failed and r['overlap']>=.75 and (accurate or warning),label+' hidden wall not flagged')
    else:
        check(accurate and not warning,label+' lost an observable wall or raised a spurious warning')
        check(r['detected']==2,label+' lost a supplied door or window')
        if mode in ('clear','approach'):
            check(r['matchedObjects']==len(r['boxes'])==len(r['furniture']),label+' incorrect object count or centers')
    if not failed:
        check(r['falseOpenings']==0,label+' spurious or misplaced opening')
    state = 'No fit' if failed else 'Review' if warning else 'Fit'
    vertices=[p for wall in r['walls'] for p in wall]
    def size(poly,k):
        return round(max(p[k] for p in poly)-min(p[k] for p in poly),3) if poly else ''
    out.append([r['room'],mode,r['seed'],state,known,round(area,3) if area is not None else '',
                round(r['overlap']*100,2) if not failed else '',round(r['wallError']*100,2) if not failed else '',
                size(r['outline'],0),size(vertices,0),size(r['outline'],1),size(vertices,1),
                len(r['furniture']),len(r['boxes']),r['matchedObjects'],r['detected'],r['falseOpenings'],
                r.get('warning') or r.get('failure','')])
with (folder/'RoomResults.csv').open('w',newline='') as f:
    writer=csv.writer(f)
    writer.writerow(['Room','Condition','Seed','Result','Reference m²','Estimate m²','Overlap %','Max wall error cm',
                     'Reference X m','Fit X m','Reference Y m','Fit Y m','Objects','Boxes','Centers within 45 cm',
                     'Correct supplied openings','False or misplaced openings','Message'])
    writer.writerows(out)
for state in ['Fit','Review','No fit']:
    print(state,sum(row[3]==state for row in out))
print('Furniture mismatches among fitted plans',sum(row[3]!='No fit' and not row[12]==row[13]==row[14] for row in out))
if failures:
    sys.exit('\n'.join(failures))
