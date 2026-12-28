import bpy,sys,re,json,collections,math,os,bmesh
from mathutils import Vector
D='/tmp/za/Z-Anatomy-LluisV/Resources/Models/FBX/'
src,=sys.argv[1:2]
bpy.ops.wm.read_factory_settings(use_empty=True); bpy.ops.import_scene.fbx(filepath=D+src+'.fbx')
bpy.context.view_layer.update()
BAD=re.compile(r'\.(j|i|t|g|[oe]\d*[lr])$')
ms=[x for x in bpy.data.objects if x.type=='MESH' and not BAD.search(x.name) and not x.name.startswith(('Cross Section','Take a','?')) and len(x.data.polygons)>0]
def path(o):
    p=[];q=o.parent
    while q: p.append(re.sub(r"\.(g|l|r|j)$",'',q.name).strip()); q=q.parent
    return p[::-1]
HEART=re.compile(r'atrium|ventricle|papillary|leaflet|coronary|circumflex artery of heart|interventricular|inferolateral branch of right|valve',re.I)
def system(n,pa,mat):
    j=' / '.join(pa+[n]).lower()
    if src.startswith('Skel'): return 'skeleton'
    if src.startswith('Joint'): return 'joints'
    if src.startswith('Musc'): return 'muscles'
    if src.startswith('Lymph'): return 'lymphatic'
    if src.startswith('Region'): return 'skin'
    if src.startswith('Nerv'): return 'nervous'
    if src.startswith('Cardio'): return 'heart' if HEART.search(n) else 'vessels'
    for k,s in (('respiratory','respiratory'),('urinary','urinary'),('genital','reproductive'),('endocrine','endocrine'),('digestive','digestive')):
        if k in j: return s
    if re.search('bronch|lung|pleura|naso|laryn',j): return 'respiratory'
    if re.search('peniS|testi|prostat|semin|ductus|epidid'.lower(),j): return 'reproductive'
    if re.search('kidney|ureter|bladder|renal|urethra',j): return 'urinary'
    return 'digestive'
def kind(n,mat,s):
    if s=='muscles' and re.match('Fascia|Articular capsule',mat): return 'cover'
    if s=='muscles' and 'fascia' in n.lower() and 'tensor' not in n.lower(): return 'cover'
    if s in('digestive','respiratory') and re.search('omentum|mesocolon|pleura|meso-app',n,re.I): return 'cover'
    if s=='nervous' and re.search('dura|suspensory|falx|tentorium',n,re.I): return 'cover'
    if re.search(r'segment of liver',n): return 'detail'
    return 'part'
NAMEC=[('gallbladder|bile duct|cystic duct|hepatic duct','#5E8C3A'),('liver','#8E3B2C'),('stomach','#E0998A'),('duoden','#D88E6F'),('jejun|ileum','#E2A08A'),('colon|caecum|rectum|append|anal canal','#C98264'),('oesoph','#D98C7A'),('pancrea','#E3B45F'),('parotid|submandib|sublingual|salivary','#E6B877'),('tongue|gingiva|pharyn|palat|nasal|mucosa','#D9776F'),('kidney','#8F3F38'),('suprarenal|adrenal','#E2A93F'),('ureter|renal pelvis|calyx|urethra','#E5C07B'),('bladder','#D9A679'),('thyroid gland|thyroid$','#B5524A'),('parathyroid','#E0A848'),('pituit|hypophys|pineal','#D98FB0'),('testis','#DDB9A0'),('prostat|seminal|epidid|ductus|ejacul','#D3A184'),('penis','#D49A86'),('spleen','#7D3550'),('thymus','#D9A7A0'),('taenia','#EBC9B0'),
('omentum|mesocolon|meso-|peritone','#EBCB7C'),('pleura','#E8C6C0'),('superior lobe','#E9A6A3'),('middle lobe','#DD8E90'),('inferior lobe','#CF7C82'),('trachea|bronch|epiglott','#E8D5A8')]
def color(n,mat,s,pa):
    l=n.lower()
    if s=='skeleton':
        if 'cartilage' in l: return '#BFD8DC'
        if re.search('incisor|canine|molar',l): return '#FBFAF4'
        return ['#EADFC4','#E4D6B6','#EFE6CF','#DFD0AE','#E8DABB'][len(re.sub(r'\W','',l))%5]
    if s=='joints': return '#BFD8DC' if mat.startswith('Cart') else ('#E9C46A' if mat=='Fat' else ('#C9B7A2' if 'capsule' in mat else '#EFE9DC'))
    if s=='muscles':
        if mat.startswith('Fascia') or 'fascia' in l: return '#E6DDD2'
        if mat.startswith(('Ligament','Articular')) or 'tendon' in l or 'tract' in l or 'retinac' in l: return '#EDE4D3'
        if mat.startswith('Bursa'): return '#A9CFE0'
        if mat.startswith('Cart'): return '#BFD8DC'
        return ['#B5443C','#A93B35','#C1524A','#9F342F','#BB4C40','#CB6054'][sum(map(ord,l.split('.')[0]))%6]
    if s=='heart':
        if re.search('leaflet|valve',l): return '#F3E3C3'
        if 'papillary' in l: return '#D98476'
        if 'artery' in l or 'branch' in l: return '#F2B134'
        if 'vein' in l or 'sinus' in l: return '#3E6FB0'
        return {'left atrium':'#D9705F','right atrium':'#B9647E','left ventricle':'#BE3A34','right ventricle':'#9C4A6B'}.get(l,'#BE3A34')
    if s=='vessels':
        if mat.startswith('Pulmonary artery'): return '#4A78B8'
        if mat.startswith('Pulmonary vein'): return '#D2413A'
        return '#3F6DB3' if mat.startswith('Vein') else '#D2342E'
    if s=='lymphatic' and not re.search('spleen|thymus|tonsil',l): return '#6FAF5B'
    if s=='skin': return '#E7B798' if not mat.startswith(('Black','Nail')) else ('#4A3428' if mat=='Black' else '#F3D9CC')
    if s=='nervous':
        m=mat.split('.')[0]
        if re.search('iris',l): return '#5C7F9E'
        if re.search('retina',l): return '#D9773F'
        if m in('Eye',): return '#F7F4EE'
        if m=='Cornea': return '#CFE6EF'
        if m=='LCR': return '#5FB3CE'
        if m=='White matter': return '#F1E9D8'
        if m.startswith('Nucleus'): return '#9C6BB0'
        if m=='Cerebellum': return '#C98BA0'
        if m=='Artery': return '#C9403A'
        if m.startswith('Nerve') or m.startswith('Bone-4') : return '#F0C23B'
        j=' '.join(pa+[n]).lower()
        if m=='Frontal lobe' or 'frontal' in j: return '#E2A39B'
        if 'parietal' in j or 'parietal' in m.lower(): return '#E8BE8E'
        if 'temporal' in j or 'temporal' in m.lower(): return '#B7C08A'
        if 'occipit' in j or 'occipital' in m.lower(): return '#93B8C9'
        if m in('Limbic lobe','Insula'): return '#C9A0C0'
        return '#DDB0A6'
    for k,c in NAMEC:
        if re.search(k,l): return c
    return '#D6917F'
BUD=dict(SkeletalSystem100=260e3,VisceralSystem100=270e3,CardioVascular41=330e3,MuscularSystem100=330e3,NervousSystem100=330e3,LymphoidOrgans100=70e3,Joints100=130e3)
BUD['Regions of human body100']=140e3
T={x.name:sum(len(p.vertices)-2 for p in x.data.polygons) for x in ms}
W={}
for x in ms:
    w=1.0
    if src.startswith('Cardio') and HEART.search(x.name): w=3.0
    if 'retinal' in x.name.lower(): w=.15
    W[x.name]=w
lo,hi=0.01,400
def tgt(k): return {n:min(t,max(48,k*W[n]*t**.72)) for n,t in T.items()}
for _ in range(50):
    k=(lo+hi)/2
    if sum(tgt(k).values())>BUD[src]: hi=k
    else: lo=k
G=tgt(lo)
groups=collections.defaultdict(list); idx=[]; used=set()
meta={}
for x in ms:
    c=collections.Counter(p.material_index for p in x.data.polygons)
    mat=x.material_slots[c.most_common(1)[0][0]].name if x.material_slots and x.material_slots[0].material else '-'
    if x.name in ('Pubic hairs','Hairs of head') or 'lashes' in x.name: continue
    mm=re.match(r'^(.*?)(?:\.(l|r))?$',x.name.strip()); nm=re.sub(r"^\((.*)\)$",r'\1',mm[1]); nm=re.sub(r"\s*\(//.*\)|\*|'$",'',nm).strip()
    pa=path(x); s=system(x.name,pa,mat)
    b=re.sub(r'[^a-z0-9]+','-',nm.lower()).strip('-')+(('-'+mm[2]) if mm[2] else ''); sid=b;i=2
    while sid in used: sid=f'{b}-{i}'; i+=1
    used.add(sid); meta[x]=(sid,nm,{'l':'left','r':'right'}.get(mm[2],''),s,[g for g in pa if g.lower()!=nm.lower()],kind(nm,mat,s),color(x.name,mat,s,pa))
dg=bpy.context.evaluated_depsgraph_get(); new=[]
for x,mt in meta.items():
    me=bpy.data.meshes.new_from_object(x); M=x.matrix_world.copy(); me.transform(M)
    if M.determinant()<0: me.flip_normals()
    bm=bmesh.new(); bm.from_mesh(me); bmesh.ops.remove_doubles(bm,verts=bm.verts,dist=1e-6); bmesh.ops.triangulate(bm,faces=bm.faces); bm.to_mesh(me); t=len(bm.faces); bm.free()
    if 'custom_normal' in me.attributes: me.attributes.remove(me.attributes['custom_normal'])
    me.materials.clear()
    for u in list(me.uv_layers): me.uv_layers.remove(u)
    for a in list(me.color_attributes): me.color_attributes.remove(a)
    o=bpy.data.objects.new('tmp_'+mt[0],me); bpy.context.scene.collection.objects.link(o)
    g=G[x.name]
    if t and g/t<.93:
        d=o.modifiers.new('d','DECIMATE'); d.ratio=g/t
    new.append((o,mt))
bpy.context.view_layer.update(); dg=bpy.context.evaluated_depsgraph_get()
fin=collections.defaultdict(list)
for o,mt in new:
    me=bpy.data.meshes.new_from_object(o.evaluated_get(dg)); me.shade_smooth()
    if not me.polygons: print('LOST',mt[0]); continue
    n=bpy.data.objects.new(mt[0]+'__',me); fin[mt[3]].append(n)
    v=[p.co for p in me.vertices]; a=[min(p[i] for p in v) for i in range(3)]; b=[max(p[i] for p in v) for i in range(3)]
    c=[(a[i]+b[i])/2 for i in range(3)]; r=math.dist(a,b)/2
    idx.append(dict(id=mt[0],name=mt[1],side=mt[2],sys=mt[3],path=mt[4],kind=mt[5],color=mt[6],c=[round(c[0],4),round(c[2],4),round(-c[1],4)],r=round(r,4),tris=len(me.polygons)))
for o in list(bpy.data.objects):
    if not o.name.endswith('__'): bpy.data.objects.remove(o)
for s,l in fin.items():
    for o in list(bpy.context.scene.collection.objects): bpy.context.scene.collection.objects.unlink(o)
    for o in l: o.name=o.name[:-2]; o.data.name=o.name; bpy.context.scene.collection.objects.link(o)
    bpy.context.view_layer.update()
    bpy.ops.export_scene.gltf(filepath=f'raw/{s}.glb',export_format='GLB',export_materials='NONE',export_texcoords=False,export_normals=True,export_yup=True,export_animations=False,use_active_scene=True)
    print('OUT',s,len(l),sum(len(o.data.polygons) for o in l),round(os.path.getsize(f'raw/{s}.glb')/1e6,1),'MB')
json.dump(idx,open(f'raw/{src}.json','w'))
