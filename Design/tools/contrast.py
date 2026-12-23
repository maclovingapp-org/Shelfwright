# Measures every text and control colour against every surface it can sit on (WCAG 2.x).
# Output feeds the contrast table in docs/design-system.md. Run: python3 Design/tools/contrast.py
def lum(h):
    h=h.lstrip('#'); r,g,b=[int(h[i:i+2],16)/255 for i in (0,2,4)]
    f=lambda c: c/12.92 if c<=0.03928 else ((c+0.055)/1.055)**2.4
    return 0.2126*f(r)+0.7152*f(g)+0.0722*f(b)
def ratio(a,b):
    la,lb=lum(a),lum(b); hi,lo=max(la,lb),min(la,lb); return (hi+0.05)/(lo+0.05)
modes={
 'light':{
  'surfaces':{'wall':'#F3EFE7','sidebar':'#EAE4D8','card':'#FCFAF5','field':'#FFFFFF','hover':'#E6DFD1','selectedRow':'#E9DED9'},
  'text':{'ink':'#1E2326','ink2':'#4B5055','ink3':'#5A5E62','accentText':'#8E2B25','ochreText':'#835A12','tealText':'#2A5E59'},
  'controls':{'control':'#7B7468','accent':'#8E2B25','focus':'#2F6B66','ledge':'#2A2F33'},
  'on':{('onAccent','#FCFAF5','#8E2B25'),('inkOnSelected','#1E2326','#E9DED9')},
 },
 'dark':{
  'surfaces':{'wall':'#18191B','sidebar':'#121315','card':'#222220','field':'#2A2A28','hover':'#2A2B2D','selectedRow':'#3A2A27'},
  'text':{'ink':'#EEE8DC','ink2':'#C2BBAE','ink3':'#A39D92','accentText':'#E58B7F','ochreText':'#E1B05A','tealText':'#86C2BA'},
  'controls':{'control':'#7C766C','accent':'#D9786C','focus':'#7DBDB5','ledge':'#D8D0C2'},
  'on':{('onAccent','#1B1513','#D9786C'),('inkOnSelected','#EEE8DC','#3A2A27')},
 },
 'light-increased':{
  'surfaces':{'wall':'#F3EFE7','sidebar':'#EAE4D8','card':'#FCFAF5','field':'#FFFFFF','hover':'#E6DFD1','selectedRow':'#E9DED9'},
  'text':{'ink':'#000000','ink2':'#2E3236','ink3':'#3E4246','accentText':'#6E1F1A','ochreText':'#5E400B','tealText':'#1C4743'},
  'controls':{'control':'#4E4A43','accent':'#6E1F1A','focus':'#1C4743','ledge':'#000000'},
  'on':{('onAccent','#FFFFFF','#6E1F1A')},
 },
 'dark-increased':{
  'surfaces':{'wall':'#18191B','sidebar':'#121315','card':'#222220','field':'#2A2A28','hover':'#2A2B2D','selectedRow':'#3A2A27'},
  'text':{'ink':'#FFFFFF','ink2':'#DDD7CC','ink3':'#C7C1B6','accentText':'#F3A89E','ochreText':'#EEC67A','tealText':'#A6D8D1'},
  'controls':{'control':'#A8A196','accent':'#EE958A','focus':'#A6D8D1','ledge':'#FFFFFF'},
  'on':{('onAccent','#120D0C','#EE958A')},
 },
}
fail=False
for mode,m in modes.items():
    print(f'## {mode}')
    print('| colour | ' + ' | '.join(m['surfaces']) + ' |')
    print('|---|' + '---|'*len(m['surfaces']))
    for name,c in list(m['text'].items())+list(m['controls'].items()):
        need=4.5 if name in m['text'] else 3.0
        cells=[]
        for s,sc in m['surfaces'].items():
            r=ratio(c,sc); ok=r>=need
            if not ok: fail=True
            cells.append(f'{r:.1f}' + ('' if ok else ' ✗'))
        print(f'| {name} ({c}, needs {need}) | ' + ' | '.join(cells) + ' |')
    for (name,fg,bg) in m['on']:
        r=ratio(fg,bg); print(f'| {name} {fg} on {bg} | {r:.1f}' + ('' if r>=4.5 else ' ✗') + ' |')
    print()
print('ALL PASS' if not fail else 'SOME FAIL')
