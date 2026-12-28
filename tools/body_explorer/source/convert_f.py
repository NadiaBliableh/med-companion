import bpy,glob,os,re,json,math,collections,bmesh
from mathutils import Matrix
SH=Matrix.Translation((0.008,-0.06,0.705))
FIX={'fibria':'fimbria','ucinate process1':'uncinate process of pancreas','jejenum':'jejunum','eigth':'eighth','opthalmic':'ophthalmic','segmennt':'segment','bronchopulmonary segm':'bronchopulmonary segment','hepataduodenal':'hepatoduodenal','heptopancreatic':'hepatopancreatic','epiglotic':'epiglottic','cardiac atrium':'atrium','papillary muscle of heart antlat':'anterolateral papillary muscle','papillary muscle of heart ant':'anterior papillary muscle','papillary muscle of heart med':'medial papillary muscle','papillary muscle of heart posmed':'posteromedial papillary muscle','papillary muscle of heart pos':'posterior papillary muscle','cornua':'uterine horns','segment1':'segment','compact bone':'(compact bone)','spongy bone':'(spongy bone)','optic choroid':'choroid of eye','hilum upper':'hilum of upper lobe','hilum lower':'hilum of lower lobe','hilum middle':'hilum of middle lobe'}
SKIP=('NIH_F_Lymph',)
def sysof(f,n):
    f=f.lower()
    if 'heart' in f: return 'heart'
    if 'vascul' in f: return 'heart' if re.search('coronary|cardiac vein|circumflex|anterior descending|marginal (branch|vein)|right marginal|left atrium|left ventric',n) else 'vessels'
    if any(k in f for k in('lung','bronch','trachea','larynx')): return 'respiratory'
    if any(k in f for k in('liver','gallb','biliary','intest','pancreas')): return 'digestive'
    if any(k in f for k in('kidney','ureter','bladder')): return 'urinary'
    if any(k in f for k in('uterus','ovar','fallop','vagina','mammary')): return 'reproductive'
    if any(k in f for k in('spleen','thymus','tonsil')): return 'lymphatic'
    if any(k in f for k in('brain','spinal','eye')): return 'nervous'
    if 'skin' in f: return 'skin'
    if 'knee' in f and re.search('menisc|cartilage',n): return 'joints'
    return 'skeleton'
def kind(f,n):
    if re.search('areola|nipple',n): return 'omit'
    if re.search(r'capsule|broad ligament|mesosalp|mesovar|pouch|conjunctiva|^fat',n): return 'cover'
    if re.search(r'impression|surface of (liver|spleen)$',n) and 'liver' in n: return 'detail'
    if re.search('bare area|porta hep|spongy|enthesis|condyle|fossa|perichond|trochlear|hilum of|ostium|orifice|os$|cervicovaginal|aqueous|pupil|lower uterine|wall of uterus',n): return 'detail'
    return 'part'
C=[('gallbladder|bile duct|cystic duct|hepatic duct|ampulla of hep|hepatopancreatic','#5E8C3A'),('ligament','#EFE9DC'),('lobe|liver|segment','#8E3B2C'),('duoden','#D88E6F'),('jejun|ileum','#E2A08A'),('colon|caecum|rectum|ileocecal','#C98264'),('pancrea','#E3B45F')]
def color(s,n,f):
    if s=='heart':
        if 'valve' in n: return '#F3E3C3'
        if 'papillary' in n: return '#D98476'
        if 'vein' in n or 'sinus' in n: return '#3E6FB0'
        if 'arter' in n or 'branch' in n: return '#F2B134'
        return {'left atrium':'#D9705F','right atrium':'#B9647E','left ventricle':'#BE3A34','right ventricle':'#9C4A6B'}.get(n,'#A63A3A')
    if s=='vessels':
        if 'pulmonary' in n: return '#D2413A' if 'vein' in n else '#4A78B8'
        return '#3F6DB3' if re.search('vein|vena',n) else '#D2342E'
    if s=='respiratory':
        if 'cartilage' in n and 'bronch' not in n: return '#BFD8DC'
        if re.search('bronch(us|i)|trachea|carina',n): return '#E8D5A8'
        return ['#E9A6A3','#DD8E90','#CF7C82','#E3999A','#D88589'][sum(map(ord,n))%5]
    if s=='digestive':
        for k,c in C:
            if re.search(k,n): return c
    if s=='urinary': return '#8F3F38' if re.search('cortex|column',n) else ('#B5594C' if 'pyramid' in n else ('#D9A679' if 'bladder' in n else '#E5C07B'))
    if s=='reproductive':
        if 'ovary' in n: return '#EBCFB0'
        if 'ligament' in n: return '#EFE0D2'
        if 'fat' in n: return '#F1D488'
        if 'duct' in n or 'sinus' in n: return '#D98A5B'
        if 'mammary' in n: return '#E7A79F'
        if re.search('tube|isthmus|infund|fimb',n): return '#DE8F8A'
        if 'cervix' in n: return '#C4676E'
        return '#CF7075' if 'vagina' not in n else '#D99492'
    if s=='lymphatic': return '#7D3550' if 'spleen' in n else '#D9A7A0'
    if s=='nervous':
        if 'eye' in f:
            for k,c in (('iris','#5C7F9E'),('retina|macula|fovea|optic disc','#D9773F'),('cornea|vitre|lens$','#CFE6EF'),('sclera','#F7F4EE'),('choroid','#8C4A3C')):
                if re.search(k,n): return c
            return '#E6D3C2'
        if 'spinal' in f: return '#F0C23B'
        for k,c in (('frontal|precentral|orbital','#E2A39B'),('parietal|postcentral|angular|supramarg|cuneus','#E8BE8E'),('temporal','#B7C08A'),('occipit|lingual|calcar','#93B8C9'),('cerebell','#C98BA0'),('nucle|amygd|thalam|putamen|caudate|pallid','#9C6BB0'),('commiss|callos|white|tract|capsule','#F1E9D8')):
            if re.search(k,n): return c
        return '#DDB0A6'
    if s=='joints': return '#BFD8DC'
    if s=='skin': return '#E7B798'
    return ['#EADFC4','#E4D6B6','#EFE6CF','#DFD0AE'][sum(map(ord,n))%4]
BUD=dict(skin=45e3,skeleton=150e3,joints=8e3,heart=70e3,vessels=110e3,respiratory=120e3,digestive=130e3,urinary=90e3,reproductive=110e3,lymphatic=20e3,nervous=230e3)
bpy.ops.wm.read_factory_settings(use_empty=True)
rec=[];used=set()
for f in sorted(glob.glob('/tmp/hra/f/*.glb')):
    b=os.path.basename(f)
    if b.startswith(SKIP) or 'Vasculature_Heart' in b: continue
    old=set(bpy.data.objects); bpy.ops.import_scene.gltf(filepath=f); bpy.context.view_layer.update()
    for o in [x for x in bpy.data.objects if x not in old and x.type=='MESH' and len(x.data.polygons)]:
        r=re.sub(r'\.\d+$','',o.name); r=re.sub('^(VH_F_|Allen_|SBU_F_)','',r); side=''
        m=re.search(r'_([LR])(?=_|$)',r)
        if m: side={'L':'left','R':'right'}[m[1]]; r=r[:m.start()]+r[m.end():]
        n=r.replace('_',' ').strip()
        for a,c in FIX.items(): n=re.sub(r'\b'+re.escape(a)+r'(?=$| )',c,n)
        if not side and re.match('(left|right) ',n) and re.search('ovary|ureter$|ligament',n): side,n=n.split(' ',1)
        n=re.sub(r' [a-k]$','',n); n=n[0].upper()+n[1:]
        nl=n.lower(); s=sysof(b,nl)
        if s=='nervous' and n[:2] in('C1','C2','C3','C4','C5','C6','C7','C8'): pass
        i0='f-'+re.sub('[^a-z0-9]+','-',nl).strip('-')+({'left':'-l','right':'-r'}.get(side,'')); i=i0;k=2
        while i in used: i=f'{i0}-{k}';k+=1
        used.add(i)
        me=bpy.data.meshes.new_from_object(o); M=SH@o.matrix_world; me.transform(M)
        if M.determinant()<0: me.flip_normals()
        bm=bmesh.new(); bm.from_mesh(me); bmesh.ops.remove_doubles(bm,verts=bm.verts,dist=1e-6); bmesh.ops.triangulate(bm,faces=bm.faces)
        if s=='skin':
            for _ in range(10): bmesh.ops.smooth_vert(bm,verts=bm.verts,factor=.5,use_axis_x=True,use_axis_y=True,use_axis_z=True)
        bm.to_mesh(me); t=len(bm.faces); bm.free(); me.materials.clear()
        if 'custom_normal' in me.attributes: me.attributes.remove(me.attributes['custom_normal'])
        for u in list(me.uv_layers): me.uv_layers.remove(u)
        for a in list(me.color_attributes): me.color_attributes.remove(a)
        rec.append(dict(id=i,name=n,side=side,sys=s,path=[],kind=kind(b,nl),color=color(s,nl,b.lower()),me=me,t=t))
    for o in list(bpy.data.objects): bpy.data.objects.remove(o)
idx=[]; os.makedirs('rawf',exist_ok=True)
for s in BUD:
    L=[r for r in rec if r['sys']==s and r['kind']!='omit']; lo,hi=.01,600
    for _ in range(50):
        k=(lo+hi)/2; S=sum(min(r['t'],max(48,k*r['t']**.72)) for r in L)
        if S>BUD[s]: hi=k
        else: lo=k
    for o in list(bpy.data.objects): bpy.data.objects.remove(o)
    tmp=[]
    for r in L:
        o=bpy.data.objects.new('t'+r['id'],r['me']); bpy.context.scene.collection.objects.link(o); g=min(r['t'],max(48,lo*r['t']**.72))
        if g/r['t']<.93: d=o.modifiers.new('d','DECIMATE'); d.ratio=g/r['t']
        tmp.append((o,r))
    bpy.context.view_layer.update(); dg=bpy.context.evaluated_depsgraph_get(); out=[]
    for o,r in tmp: out.append((bpy.data.meshes.new_from_object(o.evaluated_get(dg)),r))
    for o in list(bpy.data.objects): bpy.data.objects.remove(o)
    n=0
    for me,r in out:
        if not me.polygons: print('LOST',r['id']); continue
        me.shade_smooth(); o=bpy.data.objects.new(r['id'],me); bpy.context.scene.collection.objects.link(o)
        v=[p.co for p in me.vertices]; a=[min(p[i] for p in v) for i in range(3)]; b=[max(p[i] for p in v) for i in range(3)]; c=[(a[i]+b[i])/2 for i in range(3)]
        idx.append({**{k:r[k] for k in('id','name','side','sys','path','kind','color')},'body':'f','c':[round(c[0],4),round(c[2],4),round(-c[1],4)],'r':round(math.dist(a,b)/2,4),'tris':len(me.polygons)}); n+=len(me.polygons)
    bpy.context.view_layer.update()
    bpy.ops.export_scene.gltf(filepath=f'rawf/f-{s}.glb',export_format='GLB',export_materials='NONE',export_texcoords=False,export_normals=True,export_yup=True,export_animations=False)
    print('OUT',s,len(out),n)
json.dump(idx,open('rawf/female.json','w'))
