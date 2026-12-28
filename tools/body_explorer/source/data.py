import json,glob,re,os,collections
a=[]
for f in sorted(glob.glob('raw/*.json')): a+=json.load(open(f))
for x in a: x['body']='m'
a+=json.load(open('rawf/female.json'))
for x in a:
    if x['sys']=='skin' and re.search('penis|scrot|pubic|anal region|urogenital|perine',(x['name']+' '+' '.join(x['path'])),re.I): x['kind']='omit'
n=lambda s:re.sub(r'[^a-z0-9]+',' ',re.sub(r"\.(l|r|j|i|g|t)$",'',re.sub(r'\.txt$','',s)).lower()).strip()
K={}
for p in glob.glob('/tmp/za/desc/z/Resources/Descriptions/OriginalDescriptions/**/*',recursive=True):
    if os.path.isfile(p) and p.endswith('.txt'):
        t=open(p,encoding='utf-8',errors='replace').read()
        u=re.findall(r'https?://\S+',t)
        if u and 'wikipedia.org' in u[-1]: K.setdefault(n(os.path.basename(p)),(t,u[-1]))
def short(t):
    t=re.sub(r'https?://\S+','',t); t=re.sub(r'\s*\([^()]*(?:Greek|romanized|Latin|pronounced|lit\.)[^()]*\)','',t); P=[re.sub(r'\s+',' ',p).strip() for p in re.split(r'\n\s*\n|\n',t)]
    P=[p for p in P if len(p)>35 and not p.isupper() and re.search(r'[.]$',p)]
    if not P: return ''
    S=[s for p in P[:3] for s in re.split(r'(?<=[a-z\)])\.\s+(?=[A-Z])',p)]
    o=''
    for s in S:
        s=re.sub(r'\s*\((?:,|;|or|pl\.|from|/)[^)]*\)','',s).strip().rstrip('.')+'.'
        s=re.sub(r'\(\s*\)','',s)
        if o and len(o)+len(s)>270: break
        o=(o+' '+s).strip()
        if len(o)>150: break
    return o if len(o)<=420 else ''
OWN={
'left ventricle':'Receives oxygen-rich blood from the left atrium and pumps it into the aorta. It has the thickest wall because it pushes blood around the whole body.',
'right ventricle':'Receives oxygen-poor blood from the right atrium and pumps it through the pulmonary valve to the lungs. Its wall is thinner than the left because lung pressure is low.',
'left atrium':'Receives oxygen-rich blood from the lungs through the pulmonary veins and passes it to the left ventricle.',
'right atrium':'Receives oxygen-poor blood from the venae cavae and the coronary sinus and passes it to the right ventricle.',
'left coronary artery':'A short trunk from the start of the aorta. It divides into the anterior interventricular artery (LAD) and the circumflex artery.',
'anterior interventricular artery':'Also called the left anterior descending artery (LAD). It runs down the front of the heart in the groove between the ventricles and supplies the front wall of the left ventricle and much of the septum.',
'left anterior descending artery':'Also called the anterior interventricular artery (LAD). It runs down the front of the heart in the groove between the ventricles and supplies the front wall of the left ventricle and much of the septum.',
'circumflex artery of heart':'A branch of the left coronary artery. It curves to the left in the groove between the atrium and the ventricle.',
'left circumflex artery':'A branch of the left coronary artery. It curves to the left in the groove between the atrium and the ventricle.',
'right coronary artery':'Leaves the start of the aorta and runs to the right in the groove between the atrium and the ventricle. In most people it also supplies the pacemaker nodes.',
'septal branches of anterior interventricular artery':'Small branches of the LAD that enter the wall between the two ventricles.',
'coronary sinus':'A wide vein on the back of the heart. It collects most of the blood that has supplied the heart muscle and opens into the right atrium.',
'interventricular septum':'The muscular wall between the right and left ventricles.',
'mitral valve':'The valve between the left atrium and the left ventricle. It stops blood flowing back into the atrium when the ventricle contracts.',
'tricuspid valve':'The valve between the right atrium and the right ventricle. It stops blood flowing back into the atrium when the ventricle contracts.',
'aortic valve':'The valve between the left ventricle and the aorta. It stops blood falling back into the ventricle when it relaxes.',
'pulmonary valve':'The valve between the right ventricle and the pulmonary trunk. It stops blood falling back into the ventricle when it relaxes.',
'pulmonary trunk':'Carries oxygen-poor blood out of the right ventricle and divides into the right and left pulmonary arteries.',
'ovary':'One of the paired glands that store and release eggs and make oestrogen and progesterone.',
'body of uterus':'The main part of the uterus, above the cervix. Its thick muscular wall holds a pregnancy and contracts in labour.',
'fundus of uterus':'The rounded top of the uterus, above the openings of the uterine tubes.',
'cervix':'The narrow lower part of the uterus that opens into the vagina.',
'ampulla of uterine tube':'The widest and longest part of the uterine tube, where fertilisation usually happens.',
'fimbria of uterine tube':'Finger-like folds at the open end of the uterine tube that help guide the egg from the ovary.',
'isthmus of fallopian tube':'The narrow part of the uterine tube next to the uterus.',
'uterine tube infundibulum':'The funnel-shaped open end of the uterine tube, near the ovary.',
'mammary lobes':'Groups of milk-making gland tissue in the breast.',
'main lactiferous ducts':'Ducts that carry milk from the lobes of the breast towards the nipple.',
'suspensory ligaments':'Bands of connective tissue that support the breast between the skin and the deep fascia.',
'fundus of urinary bladder dome':'The upper part of the bladder, which rises as the bladder fills.',
'outer cortex of kidney':'The outer layer of the kidney, where blood is filtered.',
'renal pyramid':'A cone-shaped part of the inner kidney that drains urine towards a calyx.'}
OWN.update({"liver": "The largest gland in the body. It makes bile, stores sugar, makes many blood proteins and breaks down drugs and toxins.", "stomach": "A muscular bag that mixes food with acid and enzymes and releases it slowly into the duodenum.", "oesophagus": "A muscular tube that carries food from the pharynx to the stomach.", "duodenum": "The first part of the small intestine. Bile and pancreatic juice enter here.", "jejunum": "The middle part of the small intestine, where most nutrients are absorbed.", "ileum": "The last part of the small intestine. It absorbs vitamin B12 and bile salts and opens into the caecum.", "pancreas": "A gland behind the stomach. It makes digestive enzymes and the hormones insulin and glucagon.", "gallbladder": "A small sac under the liver that stores and concentrates bile.", "vermiform appendix": "A narrow blind tube attached to the caecum.", "kidney": "One of two organs that filter the blood, make urine and help control blood pressure and body fluids.", "ureter": "A muscular tube that carries urine from the kidney to the bladder.", "urinary bladder": "A muscular bag in the pelvis that stores urine.", "spleen": "An organ on the left under the ribs. It filters the blood, removes old red cells and takes part in immunity.", "trachea": "The windpipe. Rings of cartilage keep it open. It divides into the right and left main bronchi.", "diaphragm": "The main muscle of breathing. It separates the chest from the abdomen and moves down as it contracts.", "epiglottis": "A leaf-shaped flap of cartilage that helps keep food out of the airway during swallowing.", "superior lobe of left lung": "The upper of the two lobes of the left lung.", "inferior lobe of left lung": "The lower of the two lobes of the left lung.", "superior lobe of right lung": "The upper of the three lobes of the right lung.", "middle lobe of right lung": "The middle of the three lobes of the right lung.", "inferior lobe of right lung": "The lower of the three lobes of the right lung.", "left main bronchus": "Carries air to the left lung. It is longer and narrower than the right.", "right main bronchus": "Carries air to the right lung. It is wider, shorter and more vertical, so inhaled objects often lodge here.", "femur": "The thigh bone, the longest bone in the body. It joins the hip bone above and the tibia below.", "ascending aorta": "The first part of the aorta, leaving the left ventricle. The coronary arteries arise here.", "aortic arch": "The curved part of the aorta. Its branches supply the head, neck and arms.", "thoracic aorta": "The part of the aorta that runs down through the chest.", "descending aorta": "The part of the aorta that runs down through the chest and abdomen.", "abdominal aorta": "The part of the aorta below the diaphragm. It supplies the abdominal organs and divides into the common iliac arteries.", "superior vena cava": "The large vein that returns blood from the head, neck, arms and chest to the right atrium.", "inferior vena cava": "The large vein that returns blood from the lower body to the right atrium.", "inferior vena cava thoracic part": "The short part of the inferior vena cava in the chest, just before it enters the right atrium.", "inferior vena cava abdominal part": "The large vein that carries blood from the lower body up towards the heart.", "thyroid gland": "A gland in the front of the neck. Its hormones set the speed of the body's metabolism.", "suprarenal gland": "A gland on top of each kidney. It makes cortisol, aldosterone and adrenaline."})
SYN={'inferior vena cava abdominal part':'inferior vena cava','inferior vena cava thoracic part':'inferior vena cava','bifurcation of pulmonary trunk':'pulmonary trunk','vagus nerve x':'vagus nerve','descending aorta':'thoracic aorta','jejunum':'jejunum','left main bronchus':'main bronchus','right main bronchus':'main bronchus','caecum':'cecum'}
D=[];pos={};cov=collections.Counter()
for x in a:
    k=n(x['name']); e=None
    if k in OWN: e=(OWN[k],'')
    else:
        for q in (k,SYN.get(k,k),re.sub(r' (compact|spongy) bone','',k),re.sub(r'^(left|right) ','',k)):
            if q in K:
                s=short(K[q][0]); 
                if s: e=(s,K[q][1]); break
    if e:
        if e not in pos: pos[e]=len(D); D.append(e)
        x['d']=pos[e]; cov[x['body']]+=1
    x.pop('tris',None)
json.dump(D,open('out/definitions.json','w'),ensure_ascii=False,separators=(',',':'))
json.dump(a,open('out/body-index.json','w'),ensure_ascii=False,separators=(',',':'))
print(len(a),collections.Counter(x['body'] for x in a),'with definition',cov,'texts',len(D),'KB',os.path.getsize('out/definitions.json')//1024)
ids={x['id'] for x in a}
th=[x for x in a if x['id'].startswith('thalamus')]
for x in a:
    if x['id']=='hypothalamus': print('hypo',x['c'],x['r'],[t['c'] for t in th]); x['r']=.015; x['c']=[0.0,round(th[0]['c'][1]-.015,4),round(th[0]['c'][2]+.012,4)] if th else x['c']
json.dump(a,open('out/body-index.json','w'),ensure_ascii=False,separators=(',',':'))
# topics
LUNG='lobe-of-(left|right)-lung'
def T(id,k,en,ar,body,show,steps=None,**o): return dict(id=id,kind=k,title=dict(en=en,ar=ar),body=body,show=show,steps=steps or [],**o)
V=[
T('organ-heart','organ','Heart','القلب','mf',['sys:heart']),
T('organ-lungs','organ','Lungs and airways','الرئتان والمجاري التنفسية','mf',['sys:respiratory']),
T('organ-brain','organ','Brain','الدماغ','mf',['path:Brain','fre:^f-(?!.*(vertebra|horn|spinal|eye|segment-of|retina|sclera|cornea|lens|iris|cilia|vitreous|optic-disc|choroid|macula|fovea|ora-|tarsal|trabec|schlemm|suspens|corneo))','fsys:nervous'],**{'not':'tract|fasciculus|funicul|horn-of-spinal|spinal|cauda|central-canal|nerve|ganglia|cochlea|vestibule'}),
T('organ-liver','organ','Liver, gallbladder and pancreas','الكبد والمرارة والبنكرياس','mf',['re:^(liver|gallbladder|bile-duct|pancreas|pancreatic-duct|accessory-pancreatic-duct|duodenum)$','re:^f-.*(lobe$|liver|gallbladder|bile-duct|hepatic-duct|cystic-duct|pancrea|-segment)','fsys:digestive']),
T('organ-stomach','organ','Stomach and intestines','المعدة والأمعاء','m',['re:^(oesophagus|stomach|duodenum|jejunum|ascending-colon|transverse-colon|descending-colon|sigmoid-colon|vermiform-appendix|.*taenia)$']),
T('organ-kidney','organ','Kidneys and bladder','الكليتان والمثانة','mf',['sys:urinary','re:^suprarenal-gland']),
T('organ-uterus','organ','Uterus and ovaries','الرحم والمبيضان','f',['re:^f-(.*-)?(uter|ovar|cervix|vagina|fallopian)','re:^f-(ilium|pubis|ischium|sacrum|coccyx)','sys:skin'],context=['sys:skeleton','sys:skin']),
T('organ-breast','organ','Breast','الثدي','f',['re:^f-(mammary|main-lactif|suspensory-ligaments)','sys:skin'],context=['sys:skin']),
T('organ-skull','organ','Skull','الجمجمة','m',['path:Cranium','path:Extracranial bones of head','re:mandible']),
T('blood-journey','topic','The journey of blood','رحلة الدم','m',['sys:heart','re:^((superior|inferior)-vena-cava.*|.*-pulmonary-vein|pulmonary-trunk|bifurcation-of-pulmonary-trunk|ascending-aorta|aortic-arch|thoracic-aorta|(superior|middle|inferior)-lobe-of-(left|right)-lung)$'],[
 (['superior-vena-cava','inferior-vena-cava-thoracic-part'],'Oxygen-poor blood returns from the body through the superior and inferior venae cavae.','#3E6FB0'),
 (['right-atrium'],'It enters the right atrium.','#3E6FB0'),
 (['right-ventricle'],'It passes the tricuspid valve into the right ventricle.','#3E6FB0'),
 (['pulmonary-trunk','bifurcation-of-pulmonary-trunk'],'The right ventricle pumps it through the pulmonary valve into the pulmonary trunk.','#3E6FB0'),
 (['superior-lobe-of-left-lung','inferior-lobe-of-left-lung','superior-lobe-of-right-lung','middle-lobe-of-right-lung','inferior-lobe-of-right-lung'],'In the lungs, blood takes up oxygen and gives off carbon dioxide.','#9C6BB0'),
 (['left-superior-pulmonary-vein','left-inferior-pulmonary-vein','right-superior-pulmonary-vein','right-inferior-pulmonary-vein'],'Oxygen-rich blood returns through the four pulmonary veins.','#D2342E'),
 (['left-atrium'],'It enters the left atrium.','#D2342E'),
 (['left-ventricle'],'It passes the mitral valve into the left ventricle.','#D2342E'),
 (['ascending-aorta','aortic-arch','thoracic-aorta'],'The left ventricle pumps it through the aortic valve into the aorta and out to the body.','#D2342E')],later=LUNG),
T('coronary','topic','The coronary arteries','الشرايين التاجية','m',['sys:heart','re:^ascending-aorta$'],[
 (['ascending-aorta'],'The coronary arteries are the first branches of the aorta.','#D2342E'),
 (['left-coronary-artery'],'The left coronary artery is a short trunk that soon divides.','#00B8D9'),
 (['anterior-interventricular-artery','septal-branches-of-anterior-interventricular-artery'],'The LAD runs down the front, in the groove between the ventricles.','#00B8D9'),
 (['circumflex-artery-of-heart'],'The circumflex curves round to the left.','#00B8D9','left'),
 (['right-coronary-artery','right-inferolateral-branch-of-right-coronary-artery'],'The right coronary artery runs to the right and round to the back.','#00B8D9','right'),
 (['coronary-sinus'],'Most of the blood returns through the coronary sinus into the right atrium.','#3E6FB0','back')]),
T('breathing','topic','The path of air','رحلة الهواء','m',['sys:respiratory','re:^(diaphragm|thyroid-cartilage|cricoid-cartilage|nasopharynx|oropharynx|laryngopharynx)$'],[
 (['mucosa-of-nasal-cavity'],'Air enters through the nose, where it is warmed and filtered.','#00B8D9'),
 (['nasopharynx','oropharynx','laryngopharynx'],'It passes down the pharynx.','#00B8D9'),
 (['thyroid-cartilage','cricoid-cartilage','epiglottis'],'It enters the larynx. The epiglottis covers the airway during swallowing.','#00B8D9'),
 (['trachea'],'The trachea carries it into the chest.','#00B8D9'),
 (['left-main-bronchus','right-main-bronchus'],'The trachea divides into the right and left main bronchi.','#00B8D9'),
 (['superior-lobe-of-left-lung','inferior-lobe-of-left-lung','superior-lobe-of-right-lung','middle-lobe-of-right-lung','inferior-lobe-of-right-lung'],'The right lung has three lobes and the left lung has two.','#00B8D9'),
 (['diaphragm'],'The diaphragm contracts and moves down to draw air in.','#F2B134')],later=LUNG),
T('digestion','topic','The path of food','رحلة الطعام','m',['sys:digestive'],[
 (['tongue','parotid-gland-l','parotid-gland-r','submandibular-gland-l','submandibular-gland-r'],'Chewing and saliva start digestion in the mouth.','#F2B134'),
 (['oesophagus'],'Muscle waves push food down the oesophagus.','#F2B134'),
 (['stomach'],'The stomach mixes food with acid and enzymes.','#F2B134'),
 (['duodenum'],'The duodenum receives bile and pancreatic juice.','#F2B134'),
 (['liver','gallbladder','bile-duct','pancreas'],'The liver makes bile, the gallbladder stores it, and the pancreas makes enzymes.','#8FBF4D'),
 (['jejunum'],'Most nutrients are absorbed in the small intestine.','#F2B134'),
 (['ascending-colon','transverse-colon','descending-colon','sigmoid-colon'],'The colon absorbs water and moves the remaining waste along.','#F2B134')]),
T('ovulation','topic','The path of the egg','رحلة البويضة','f',['re:^f-.*(uterus|uterine-tube|ovary|ovarian-lig|cervix|fallopian)'],[
 (['f-ovary-l','f-ovary-r'],'An ovary releases an egg, usually once in each cycle.','#F2B134'),
 (['f-fimbria-of-uterine-tube-l','f-fimbria-of-uterine-tube-r','f-uterine-tube-infundibulum-l','f-uterine-tube-infundibulum-r'],'The fimbriae sweep it into the uterine tube.','#00B8D9'),
 (['f-ampulla-of-uterine-tube-l','f-ampulla-of-uterine-tube-r'],'Fertilisation usually happens in the ampulla.','#00B8D9'),
 (['f-isthmus-of-fallopian-tube-l','f-isthmus-of-fallopian-tube-r'],'The early embryo moves along the isthmus.','#00B8D9'),
 (['f-fundus-of-uterus','f-body-of-uterus'],'It implants in the lining of the uterus.','#D2342E'),
 (['f-cervix'],'The cervix is the lower opening of the uterus.','#00B8D9')])]
C=[dict(case_key='abu_ahmad_stemi',body='m',title=dict(en='Inside the patient',ar='داخل جسم المريض'),show=['sys:heart','re:^ascending-aorta$','sys:skeleton','sys:respiratory'],context=['sys:skeleton','sys:respiratory'],focus='left-ventricle',
 steps=[(['anterior-interventricular-artery','septal-branches-of-anterior-interventricular-artery'],'The LAD is blocked. No blood reaches the muscle beyond the blockage.','#E11D1D'),
 (['zone'],'The front wall of the left ventricle is short of oxygen. This is the area at risk.','#4A1230'),
 (['zone'],'Pain: heart muscle without oxygen sends pain signals. The brain feels them as heavy central chest pain, sometimes in the jaw or arm.','#4A1230'),
 (['zone'],'Pale and sweaty: the body reacts with a strong sympathetic response.','#4A1230'),
 (['zone'],'ECG: ST elevation in V1 to V4, the leads that look at the front wall.','#4A1230')],
 zone=dict(of='left-ventricle',near=['anterior-interventricular-artery'],dist=.021),marker=dict(of='anterior-interventricular-artery',top=.2))]
json.dump(dict(needs_review=True,views=V),open('out/topics.json','w'),ensure_ascii=False,indent=1); json.dump(dict(needs_review=True,cases=C),open('out/cases.json','w'),ensure_ascii=False,indent=1)
for v in V+C:
    for s in v['steps']:
        for i in s[0]:
            if i not in ids and i!='zone': print('BAD ID',v.get('id',v.get('case_key')),i)
