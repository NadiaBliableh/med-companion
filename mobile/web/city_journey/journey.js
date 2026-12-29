// رحلة المدن: كتالوج عناصر بتفتح بساعات الدراسة، والطالب بيوزّعها بمدنه. البيانات كلها بـ data.json
(async()=>{
const Q=new URLSearchParams(location.search),L=Q.get('lang')==='en'?'en':'ar',DEMO=Q.has('demo');
const TX={ar:{map:'الخريطة',back:'المدينة',title:'رحلة طبيب في فلسطين',next:'العنصر القادم: ',after:' بعد ',nc:'المدينة القادمة: ',lf:'، باقي ',lastC:'كل المدن مفتوحة',go:'الذهاب إلى ',opened:'مدينة جديدة: ',newIn:'مشروعها: ',pj:'مشروع المدينة: ',pdone:'اكتمل المشروع: ',later:'لاحقاً',placed:'تمت الإضافة: ',h:' ساعة',all:'كل العناصر مفتوحة',left:'باقي ',toOpen:' حتى يفتح: ',city:'أرض جديدة كل 40 ساعة',cityLock:' تفتح عند ',tap:'الضغط على الأرض بيحط: ',busy:'هاد المكان مش مناسب، في أماكن فاضية ثانية.',full:'المدينة وصلت الحد الأعلى من العناصر.',rot:'تدوير',mv:'نقل',del:'إزالة',ok:'تم',mvto:'الضغط على المكان الجديد',pick:'اختيار عنصر من القائمة',no3d:'العرض ثلاثي الأبعاد غير مدعوم على هذا الجهاز.',study:' ساعة دراسة',of:' من ',open:' مدينة مفتوحة',demo:'تجربة: +5 ساعات'},
en:{map:'Map',back:'City',title:"A doctor's journey across Palestine",next:'Next item: ',after:' in ',nc:'Next city: ',lf:', left: ',lastC:'All cities are open',go:'Go to ',opened:'New city: ',newIn:'Its project: ',pj:'City project: ',pdone:'Project complete: ',later:'Later',placed:'Added: ',h:' h',all:'Everything is unlocked',left:'',toOpen:' left to unlock: ',city:'New land every 40 hours',cityLock:' unlocks at ',tap:'Tap the ground to place: ',busy:'It does not fit here. Try another spot.',full:'This city has reached its item limit.',rot:'Rotate',mv:'Move',del:'Remove',ok:'Done',mvto:'Tap the new spot',pick:'Pick something from the list',no3d:'3D is not supported on this device.',study:' h studied',of:' of ',open:' cities open',demo:'Demo: +5 hours'}}[L];
document.documentElement.lang=L;document.documentElement.dir=L==='ar'?'rtl':'ltr';
for(const[k,v]of[['primary','--p'],['onPrimary','--op'],['surface','--s'],['text','--t'],['muted','--m'],['border','--b'],['background','--bg']]){const c=Q.get(k);if(/^[0-9a-f]{6}$/i.test(c||''))document.documentElement.style.setProperty(v,'#'+c)}
const send=(type,payload={})=>{const m={source:'city-journey',type,payload};try{window.JourneyBridge&&window.JourneyBridge.postMessage(JSON.stringify(m))}catch(e){}if(parent!==window)parent.postMessage(m,'*')};
let W=0,H=0;const $=i=>document.getElementById(i),T=THREE,clamp=(v,a=0,b=1)=>Math.max(a,Math.min(b,v));
let CFG;try{CFG=window.JOURNEY_DATA||await(await fetch('data.json')).json()}catch(e){send('journey.error',{reason:'data'});return}
const CT=CFG.cities,IT=CFG.items,byId=Object.fromEntries(IT.map(i=>[i.id,i])),G=CFG.grid,HC=CFG.hours_per_city;
const OUT=[[35.10,33.09],[35.32,33.10],[35.5,33.12],[35.55,33.28],[35.62,33.27],[35.65,33.15],[35.64,32.85],[35.65,32.68],[35.57,32.64],[35.55,32.4],[35.57,32.1],[35.53,31.8],[35.48,31.5],[35.4,31.2],[35.42,31],[35.3,30.8],[35.17,30.5],[35.15,30.15],[35.05,29.85],[34.97,29.55],[34.9,29.5],[34.75,29.85],[34.55,30.4],[34.4,30.85],[34.22,31.32],[34.4,31.52],[34.55,31.7],[34.65,31.9],[34.76,32.08],[34.87,32.45],[34.93,32.7],[34.95,32.83],[35.07,32.84],[35.08,32.95]];
let R;try{R=new T.WebGLRenderer({canvas:$('c'),antialias:true,alpha:true})}catch(e){$('msg').textContent=TX.no3d;send('journey.error',{reason:'webgl'});return}
R.shadowMap.enabled=true;R.shadowMap.type=T.PCFSoftShadowMap;const PR=Math.min(devicePixelRatio,2);
const SKY=new T.Color(getComputedStyle(document.documentElement).getPropertyValue('--bg').trim()||'#cfe6f5');
const lights=s=>{s.add(new T.HemisphereLight('#ffffff','#d3dcc0',.76));const l=new T.DirectionalLight('#fff1d6',.5);l.position.set(14,24,14);s.add(l);return l};
const S=new T.Scene();S.background=SKY;const sun=lights(S);sun.castShadow=true;sun.shadow.mapSize.set(2048,2048);sun.shadow.bias=-.0006;Object.assign(sun.shadow.camera,{left:-20,right:20,top:20,bottom:-20,far:70});
const cam=new T.PerspectiveCamera(35,1,.1,300);
const M={},mat=c=>M[c]||(M[c]=new T.MeshLambertMaterial({color:c,flatShading:true}));
const add=(g,geo,c,x=0,y=0,z=0)=>{const m=new T.Mesh(geo,mat(c));m.position.set(x,y,z);m.castShadow=m.receiveShadow=true;g.add(m);return m};
const box=(g,w,h,d,c,x,y,z)=>add(g,new T.BoxGeometry(w,h,d),c,x,y+h/2,z);
const cyl=(g,a,b,h,c,x,y,z,n=12)=>add(g,new T.CylinderGeometry(a,b,h,n),c,x,y+h/2,z);
const cross=(g,x,y,z,s=1)=>{box(g,.18*s,.6*s,.06,'#E24B4A',x,y-.3*s,z);box(g,.6*s,.18*s,.06,'#E24B4A',x,y-.09*s,z)};
const wins=(g,x,y,z,nx,ny,dx=.6,dy=.75)=>{for(let i=0;i<nx;i++)for(let j=0;j<ny;j++)box(g,.32,.4,.05,'#8cc3ea',x+i*dx,y+j*dy,z)};
const tree=(g,x,z,s=1)=>{cyl(g,.07*s,.1*s,.5*s,'#854F0B',x,0,z,6);add(g,new T.IcosahedronGeometry(.45*s,0),'#5b9a32',x,.8*s,z);add(g,new T.IcosahedronGeometry(.3*s,0),'#76b545',x+.12*s,1.15*s,z)};
const house=(g,x,y,z,s=1,c='#efe2c6')=>{box(g,s,s*.8,s,c,x,y,z);box(g,s*1.08,.08,s*1.08,'#d8c49c',x,y+s*.8,z);box(g,s*.2,s*.3,.04,'#6f8fa8',x,y+s*.25,z+s*.51)};

// دمج أشكال العنصر بشكل واحد (draw call واحد) عشان يضل خفيف على التلفون
const VM=new T.MeshLambertMaterial({vertexColors:true});
const bake=g=>{g.updateMatrixWorld(true);const pos=[],col=[];g.traverse(o=>{if(!o.isMesh)return;const q=(o.geometry.index?o.geometry.toNonIndexed():o.geometry.clone()).applyMatrix4(o.matrixWorld),a=q.attributes.position.array,c=o.material.color;for(let i=0;i<a.length;i+=3){pos.push(a[i],a[i+1],a[i+2]);col.push(c.r,c.g,c.b)}});const b=new T.BufferGeometry();b.setAttribute('position',new T.Float32BufferAttribute(pos,3));b.setAttribute('color',new T.Float32BufferAttribute(col,3));b.computeVertexNormals();const m=new T.Mesh(b,VM);m.castShadow=m.receiveShadow=true;return m};
const city=new T.Group(),map=new T.Group();S.add(city,map);
{const g=new T.Group();box(g,26,.8,20.5,'#a9cf7a',0,-.8,.25);box(g,26,1.1,20.5,'#9b7a54',0,-1.9,.25);box(g,26,.04,2,'#8f949c',0,.02,5);for(let i=-12;i<13;i+=2)box(g,.9,.02,.1,'#ffffff',i,.06,5);[3.94,6.06].forEach(z=>box(g,26,.07,.14,'#e2e2e2',0,.02,z));city.add(bake(g))}
const lands={};
const hill=(g,x,z,r,h,c)=>{const m=add(g,new T.SphereGeometry(r,10,5,0,Math.PI*2,0,Math.PI/2),c,x,0,z);m.scale.y=h/r;m.rotation.y=x};
const boat=(g,x,z,k=1,sail)=>{const b=new T.Group();box(b,1.6*k,.35*k,.6*k,'#c0583a',0,.08,0);cyl(b,.04,.04,1.3*k,'#854F0B',.1,.35*k,0,6);if(sail){const m=add(b,new T.ConeGeometry(.55*k,1.1*k,3),'#ffffff',.1,1*k,0);m.scale.z=.15}else box(b,.6*k,.4*k,.4*k,'#ffffff',-.35*k,.43*k,0);b.position.set(x,0,z);g.add(b);boats.push(b)};
const palm=(g,x,z)=>{cyl(g,.08,.13,1.7,'#9a6b3a',x,0,z,6);for(let i=0;i<6;i++){const m=add(g,new T.ConeGeometry(.16,1,4),'#5b9a32',x+Math.cos(i*1.047)*.42,1.7,z+Math.sin(i*1.047)*.42);m.rotation.set(Math.sin(i*1.047)*1.75,0,-Math.cos(i*1.047)*1.75)}};
const orange=(g,x,z)=>{tree(g,x,z,1);for(let i=0;i<5;i++)add(g,new T.SphereGeometry(.09,6,5),'#f28c1e',x+Math.cos(i*1.3)*.42,.7+(i%3)*.2,z+Math.sin(i*1.3)*.42)};
const boats=[];
const LAND={hills(g){hill(g,-5,-3.9,3,3.2,'#7fb052');hill(g,4.9,-3.9,3,3.6,'#6a9e42')},plain(){},
sea(g){box(g,26,.06,3.9,'#4ea3dc',0,0,-5);box(g,26,.05,.5,'#f0dcae',0,0,-3.4)},
desert(g){box(g,26,.03,20.4,'#ecd296',0,0,3.25);hill(g,-5.2,-4.8,2.8,1.2,'#e3c27c');hill(g,4.8,-4.6,3.2,1.6,'#dcb66b')}};
const row=(g,a,c)=>a.forEach((p,i)=>house(g,p[0],0,p[1],.85+.12*(i%3),c||'#efe2c6'));
const MARK={
nablus(g){g.children[0].scale.y*=1.3;g.children[1].scale.y*=1.35;hill(g,0,-5.6,1.4,1.3,'#8dbd60');row(g,[[-6.4,-.9],[-5.2,-.7],[5.2,-.6],[6.5,-.8],[-6.9,1.3],[6.9,1]])},
jenin(g){for(let r=0;r<4;r++){box(g,22,.08,.45,'#7a9c3c',0,0,-3.2-r*1);for(let i=0;i<13;i++)add(g,new T.SphereGeometry(.2,8,6),'#2f7a32',-10.2+i*1.7,.2,-3.2-r*1)}row(g,[[-6.6,-1],[-5.4,-1.3],[5.6,-1.2],[6.8,-.8]])},
tulkarm(g){for(let i=0;i<12;i++)for(let r=0;r<3;r++)tree(g,-11+i*2,-6-(-r)*1.3,.9);row(g,[[-6.6,-.9],[-5.4,-1.2],[5.6,-1.1],[6.8,-.7]])},
ramallah(g){[[-6.3,-1,2.2],[-5,-1.3,3],[5.2,-1.2,2.7],[6.6,-1,2],[-6.9,1.2,1.6],[7,1.2,1.7]].forEach(p=>{box(g,1.1,p[2],1.1,'#e9dfc9',p[0],0,p[1]);wins(g,p[0]-.28,.5,p[1]+.57,2,Math.floor(p[2]/.75)-0||1)})},
jerusalem(g){const q=new T.Group();q.position.x=4.2;g.add(q);box(q,8,1,4,'#e3d2ac',0,0,-4.8);cyl(q,1.35,1.35,1.2,'#4f93c4',0,1,-4.8,8);cyl(q,.95,.95,.45,'#d9b75c',0,2.2,-4.8,16);add(q,new T.SphereGeometry(1,24,12,0,Math.PI*2,0,Math.PI/2),'#eab02e',0,2.65,-4.8);cyl(q,.03,.03,.5,'#eab02e',0,3.6,-4.8,6);for(let i=-8;i<=8;i++)box(q,.3,.35,.3,'#d6c396',i*.48,1,-2.95);row(g,[[-6.4,-4.6],[-5.2,-5.6],[-3.6,-5.2],[-6.6,-1.4],[6.6,-1.2]],'#ead9b3')},
bethlehem(g){box(g,2.6,1.5,1.6,'#e6d6b0',5.6,0,-1.2);const r=add(g,new T.CylinderGeometry(.92,.92,2.6,3),'#b5764b',5.6,1.75,-1.2);r.rotation.set(Math.PI/2,Math.PI/2,0,'YXZ');r.scale.set(.9,1,.6);box(g,.8,3,.8,'#e6d6b0',7.2,0,-1.2);add(g,new T.ConeGeometry(.65,1,4),'#b5764b',7.2,3.5,-1.2).rotation.y=Math.PI/4;row(g,[[-6.4,-.9],[-5.2,-.7],[-6.9,1.3]])},
hebron(g){box(g,3.4,1.9,2.2,'#dcc79a',5.7,0,-1.1);for(let i=0;i<6;i++)box(g,.3,1.6,.08,'#cbb584',4.3+i*.56,.1,.02);[[4.3,-1.9],[7.1,-1.9]].forEach(p=>{box(g,.55,3.2,.55,'#e3d2ac',p[0],0,p[1]);add(g,new T.SphereGeometry(.28,10,6),'#d8c49c',p[0],3.3,p[1])});row(g,[[-6.4,-.9],[-5.2,-.7],[-6.9,1.3]])},
gaza(g){boat(g,4,-5.3,.9,1);boat(g,-4.6,-5.5,.8);boat(g,6.6,-6.1,.6,1);[-7.4,-5.4,5.2,7.3].forEach(x=>palm(g,x,-2.6));row(g,[[-6.6,-1],[-5.4,-1.2],[5.7,-1],[6.9,-.8]])},
beersheba(g){[[-6.2,-1.2],[5.6,-1.2],[6.9,.6]].forEach(p=>{const m=add(g,new T.CylinderGeometry(.75,.75,2,3),'#5a4636',p[0],.35,p[1]);m.rotation.z=Math.PI/2;m.scale.x=.9;box(g,.5,.5,.04,'#c0583a',p[0],0,p[1]+.68)});palm(g,-7.3,.4);palm(g,7.4,-1.8);palm(g,-4.7,-1.8)},
jaffa(g){boat(g,5.4,-5.3,.9,1);box(g,.9,3.2,.9,'#ead9b3',-6.6,0,-1.6);box(g,1.1,.15,1.1,'#d8c49c',-6.6,2.2,-1.6);const c=add(g,new T.CylinderGeometry(.3,.3,.05,20),'#ffffff',-6.6,2.75,-1.13);c.rotation.x=Math.PI/2;add(g,new T.ConeGeometry(.7,.7,4),'#1D9E75',-6.6,3.55,-1.6).rotation.y=Math.PI/4;[[5.1,-2.2],[6.4,-2],[7.4,-.8],[6,-.6]].forEach(p=>orange(g,...p));row(g,[[-5.2,-1.6],[-6.9,.9]])},
haifa(g){hill(g,-6.2,-1.2,1.9,1.9,'#6a9e42');boat(g,4,-5.4,1.4);cyl(g,.35,.5,2.6,'#ffffff',-6.8,0,-5.6);cyl(g,.37,.42,.5,'#E24B4A',-6.8,1.4,-5.6);cyl(g,.05,.42,.5,'#E24B4A',-6.8,2.6,-5.6);row(g,[[5.6,-1.9],[6.8,-1.6],[6.9,.6]],'#ffffff')},
acre(g){box(g,24,1.3,.55,'#d9c594',0,0,-3.5);for(let i=0;i<30;i++)box(g,.4,.3,.55,'#d9c594',-11.4+i*.78,1.3,-3.5);[-11.6,11.6].forEach(x=>cyl(g,.8,.9,1.9,'#cdb780',x,0,-3.5,12));boat(g,3.4,-5.6,1,1);boat(g,-4,-5.8,.8);cyl(g,.25,.3,2.8,'#efe2c6',-6,0,-1.2,10);add(g,new T.ConeGeometry(.36,.7,10),'#1D9E75',-6,3.15,-1.2);add(g,new T.SphereGeometry(.7,14,8,0,Math.PI*2,0,Math.PI/2),'#1D9E75',-7,.9,-1.2);box(g,1.4,.9,1.4,'#efe2c6',-7,0,-1.2);row(g,[[5.6,-1.4],[6.8,-1.1]])}};
CT.forEach(c=>{const g=lands[c.id]=new T.Group();LAND[c.land](g);MARK[c.id]&&MARK[c.id](g);const m=bake(g);m.position.z=-3;m.visible=false;lands[c.id]=m;city.add(m)});

const sph=(g,r,c,x,y,z,sx=1,sy=1,sz=1)=>{const m=add(g,new T.SphereGeometry(r,14,10),c,x,y,z);m.scale.set(sx,sy,sz);return m};
const bld=(g,w,h,d,c,roof,o={})=>{const x=o.x||0,z=o.z||0;box(g,w,h,d,c,x,0,z);box(g,w+.14,.16,d+.14,roof,x,h,z);const nx=Math.max(1,Math.floor((w-.3)/.62)),ny=Math.floor((h-(o.base||1.05)-.1)/.75);wins(g,x-(nx-1)*.31,o.base||1.05,z+d/2+.02,nx,ny,.62,.75);for(let j=0;j<ny;j++)for(let i=0,n=Math.floor((d-.2)/.7);i<n;i++)box(g,.05,.4,.32,'#8cc3ea',x+w/2+.02,(o.base||1.05)+j*.75,z-(n-1)*.35+i*.7);if(o.door!==0){box(g,.62,.85,.06,roof,x,0,z+d/2+.03);box(g,1,.08,.4,roof,x,.92,z+d/2+.2)}};
// إنسان: ألوان وشعر وأدوات
const man=(g,o)=>{const s=o.skin||'#e8b998',c=o.coat||'#ffffff',p=o.pants||'#3d4a63';
[-.1,.1].forEach(x=>{box(g,.15,.38,.17,p,x,.06,0);box(g,.16,.08,.26,'#2b2b2b',x,0,.04)});
const b=cyl(g,.2,.27,.55,c,0,.4,0,10);if(o.dress)cyl(g,.24,.34,.4,c,0,.12,0,10);if(o.shirt)box(g,.14,.4,.06,o.shirt,0,.5,.21);
[-1,1].forEach(k=>{const a=add(g,new T.CylinderGeometry(.065,.075,.46,8),c,k*.29,.68,0);a.rotation.z=k*.3;sph(g,.075,s,k*.36,.44,.02)});
sph(g,.27,s,0,1.2,0,1,1.05,1);[-.09,.09].forEach(x=>sph(g,.032,'#2b2b2b',x,1.23,.25));
const h=o.hairc||'#3a2a20';
if(o.hair==='hijab'){sph(g,.31,h,0,1.24,-.05,1,1.05,1);cyl(g,.2,.27,.2,h,0,.84,0,12);sph(g,.24,s,0,1.2,.1);[-.09,.09].forEach(x=>sph(g,.032,'#2b2b2b',x,1.23,.33))}
else if(o.hair==='long'){sph(g,.29,h,0,1.28,-.05);box(g,.46,.42,.16,h,0,.86,-.2);sph(g,.24,s,0,1.17,.08);[-.09,.09].forEach(x=>sph(g,.032,'#2b2b2b',x,1.21,.31))}
else if(o.hair==='cap'){sph(g,.29,h,0,1.31,-.02,1,.8,1)}
else if(o.hair==='kufiya'){sph(g,.31,'#ffffff',0,1.25,-.06,1,1.02,1);box(g,.5,.4,.1,'#ffffff',0,.86,-.24);const r=add(g,new T.TorusGeometry(.24,.035,6,18),'#222222',0,1.42,-.02);r.rotation.x=Math.PI/2;sph(g,.24,s,0,1.17,.09);[-.09,.09].forEach(x=>sph(g,.032,'#2b2b2b',x,1.21,.32));for(let i=0;i<5;i++)box(g,.05,.05,.02,'#222222',-.18+i*.09,.92,-.3)}
else if(o.hair!=='bald'){sph(g,.285,h,0,1.28,-.06,1,.95,1)}
if(o.beard)sph(g,.19,h,0,1.07,.1,1,.75,1);
if(o.glasses)[-.1,.1].forEach(x=>{const r=add(g,new T.TorusGeometry(.07,.014,6,14),'#222222',x,1.23,.3)});
if(o.mask)box(g,.3,.15,.08,'#a9dcef',0,1.05,.24);
if(o.steth){const r=add(g,new T.TorusGeometry(.17,.022,6,18),o.steth,0,.9,.06);r.rotation.x=1.2;box(g,.03,.24,.03,o.steth,.1,.6,.25);sph(g,.045,'#c9c9c9',.1,.58,.27)}
if(o.board){box(g,.24,.32,.03,'#b5764b',.36,.42,.16);box(g,.19,.25,.02,'#ffffff',.36,.45,.185)}
if(o.bag){box(g,.3,.26,.16,o.bag,-.42,.16,.05);cross(g,-.42,.33,.14,.25)}
if(o.flask){cyl(g,.03,.09,.2,'#5DCAA5',.38,.46,.1,10)}
if(o.stick){cyl(g,.025,.025,.75,'#854F0B',.4,0,.1,6)}
if(o.balloon){cyl(g,.008,.008,.9,'#777777',.38,.45,0,4);sph(g,.18,'#E24B4A',.38,1.5,0,1,1.15,1)}
if(o.badge)box(g,.1,.12,.02,o.badge,-.11,.72,.235)};
const heart=(g,c,x,y,z,k=1)=>{[-1,1].forEach(s=>sph(g,.3*k,c,x+s*.21*k,y+.2*k,z,1,1,.6));const m=add(g,new T.ConeGeometry(.47*k,.72*k,16),c,x,y-.24*k,z);m.rotation.x=Math.PI;m.scale.z=.55};
const wheel=(g,x,z,r=.2)=>{const w=add(g,new T.CylinderGeometry(r,r,.12,14),'#2c2c2c',x,r,z);w.rotation.x=Math.PI/2};
const MK={
tent(g){const m=add(g,new T.ConeGeometry(1.15,1.4,4),'#f3b04a',0,.7,0);m.rotation.y=Math.PI/4;box(g,.5,.7,.05,'#c9d3de',0,0,.75);cross(g,0,1,.5,.6)},
clinic(g){bld(g,2.6,1.7,1.6,'#eeedfe','#534AB7',{base:.6,door:0});box(g,.55,1,.06,'#534AB7',0,0,.84);cross(g,0,1.4,.86,.55)},
pharmacy(g){bld(g,1.7,1.6,1.5,'#eef8ea','#3B8D3B',{base:3,door:0});box(g,1.2,.7,.06,'#9cc9ea',-.1,.35,.77);box(g,1.7,.1,.5,'#3B8D3B',0,1.15,.95);box(g,.14,.5,.1,'#3B8D3B',0,1.8,.5);box(g,.5,.14,.1,'#3B8D3B',0,1.98,.5)},
emergency(g){bld(g,3.7,2,2.1,'#fdeeee','#E24B4A',{z:-.3,base:.7,door:0});box(g,1.5,1.2,.06,'#9cc9ea',0,0,.79);box(g,2.2,.14,1,'#E24B4A',0,1.35,1);[-1,1].forEach(x=>cyl(g,.06,.06,1.35,'#777777',x,0,1.35,6));cross(g,0,2.55,.5,1)},
lab(g){bld(g,2.6,1.9,1.5,'#e1f5ee','#0F6E56',{base:.6,door:0});cyl(g,.12,.4,.7,'#5DCAA5',.5,2.05,0,14);cyl(g,.12,.12,.25,'#d5efe6',.5,2.75,0,14);box(g,.5,.95,.06,'#0F6E56',0,0,.78)},
dental(g){bld(g,1.7,1.7,1.5,'#e6f1fb','#378ADD',{base:3});sph(g,.32,'#ffffff',-.14,2.35,0,1,.95,1);sph(g,.32,'#ffffff',.14,2.35,0,1,.95,1);[-.2,.2].forEach(x=>{const m=add(g,new T.ConeGeometry(.17,.5,10),'#ffffff',x,2,0);m.rotation.x=Math.PI})},
heart(g){bld(g,2.6,2.9,2.5,'#fbeaf0','#D4537E');heart(g,'#E24B4A',0,3.75,0,1.3)},
kids(g){bld(g,1.9,2.6,2.3,'#fff3c9','#EF9F27',{x:-.9});bld(g,1.8,1.9,2.3,'#d8f0ff','#378ADD',{x:.95,door:0});add(g,new T.ConeGeometry(.75,1,16),'#E24B4A',-.9,3.25,0);['#E24B4A','#1D9E75','#7F77DD'].forEach((c,i)=>{sph(g,.2,c,.45+i*.45,2.9+(i%2)*.25,.3);cyl(g,.01,.01,.8,'#777777',.45+i*.45,2.05,.3,4)})},
imaging(g){bld(g,2.7,2.4,2.4,'#e4e9f2','#2c4a73',{base:1.05});const t=add(g,new T.TorusGeometry(.5,.16,10,24),'#ffffff',0,3.15,0);sph(g,.12,'#5fd0ff',0,3.75,0);box(g,1,.1,.3,'#8fa3c0',0,2.55,0)},
hospital(g){bld(g,3.6,4.8,2.1,'#d6d3f8','#534AB7',{z:-.3});box(g,2.2,.14,.9,'#534AB7',0,1,1.1);[-1,1].forEach(x=>cyl(g,.06,.06,1,'#777777',x,0,1.4,6));cross(g,0,5.7,-.3,1.4);cyl(g,.05,.05,.4,'#777777',0,4.96,-.32,6)},
college(g){bld(g,4.6,2.5,2,'#efe2c6','#b5764b',{z:-.35,door:0});for(let i=0;i<5;i++)cyl(g,.11,.13,1.9,'#ffffff',-1.2+i*.6,.15,1,10);box(g,3.1,.15,.9,'#d8c49c',0,0,1);box(g,3,.18,.8,'#d8c49c',0,2.05,1);const m=add(g,new T.CylinderGeometry(.95,.95,.7,3),'#b5764b',0,2.55,1);m.rotation.set(Math.PI/2,Math.PI,0);m.scale.set(1.75,1,.6);sph(g,.75,'#cfa06b',0,2.65,-.35,1,.8,1)},
research(g){cyl(g,1.25,1.25,3,'#e8f4f8',0,0,0,24);[.9,1.8,2.6].forEach(y=>cyl(g,1.28,1.28,.38,'#5aa7d0',0,y,0,24));sph(g,1.2,'#9fd6ee',0,3,0,1,.7,1);box(g,.6,.8,.1,'#2c4a73',0,0,1.24);cyl(g,.04,.04,.9,'#777777',0,3.75,0,6);sph(g,.1,'#E24B4A',0,4.7,0)},
tower(g){box(g,2.7,1.2,2.7,'#c9d6e6',0,0,0);bld(g,2.1,7.2,2.1,'#dfeefa','#185FA5',{});bld(g,1.2,1,1.2,'#eaf4fd','#185FA5',{x:0,z:0,door:0,base:9});box(g,1.3,1.2,1.3,'#eaf4fd',0,7.3,0);box(g,1.4,.12,1.4,'#185FA5',0,8.5,0);cross(g,0,8.05,.68,1);cyl(g,.04,.04,1,'#777777',0,8.6,0,6);sph(g,.09,'#E24B4A',0,9.65,0)},
campus(g){bld(g,2.4,5.6,2.4,'#d6d3f8','#534AB7',{z:-.5});bld(g,1.7,3.8,2.6,'#dff3ec','#0F6E56',{x:-2.05,z:-.4,door:0});bld(g,1.7,3.8,2.6,'#fdeeee','#E24B4A',{x:2.05,z:-.4,door:0});cyl(g,.75,.75,.06,'#54585f',-2.05,3.97,-.4,24);[-.2,.2].forEach(x=>box(g,.1,.03,.6,'#ffffff',-2.05+x,4.03,-.4));box(g,.4,.03,.1,'#ffffff',-2.05,4.03,-.4);cross(g,0,6.6,-.5,1.5);cyl(g,.05,.05,.5,'#777777',0,5.7,-.52,6);box(g,2.8,.14,1.1,'#534AB7',0,1.1,1.2);[-1.25,1.25].forEach(x=>cyl(g,.07,.07,1.1,'#777777',x,0,1.6,6));[-2.4,2.4].forEach(x=>tree(g,x,1.5,.7))},
student_f:g=>man(g,{hair:'hijab',hairc:'#7F77DD',coat:'#ffffff',shirt:'#cecbf6',board:1}),
student_m:g=>man(g,{hairc:'#2b1d14',coat:'#ffffff',shirt:'#85B7EB',bag:'#3d4a63'}),
nurse:g=>man(g,{hair:'long',hairc:'#5b3a22',coat:'#7cc6de',pants:'#7cc6de',board:1}),
doctor_f:g=>man(g,{hair:'hijab',hairc:'#1D9E75',coat:'#ffffff',shirt:'#9FE1CB',steth:'#2c4a73',dress:1}),
doctor_m:g=>man(g,{hairc:'#2b1d14',beard:1,coat:'#ffffff',shirt:'#378ADD',steth:'#2c2c2c',skin:'#d9a27c'}),
paramedic:g=>man(g,{hair:'cap',hairc:'#E24B4A',coat:'#E24B4A',pants:'#2c2c2c',bag:'#ffffff',badge:'#FAC775'}),
pharmacist:g=>man(g,{hair:'hijab',hairc:'#639922',coat:'#ffffff',shirt:'#C0DD97',bag:'#e9f7df',glasses:1}),
labtech:g=>man(g,{hairc:'#6b4a2e',coat:'#ffffff',shirt:'#5DCAA5',glasses:1,flask:1,mask:1}),
pediatric:g=>man(g,{hair:'long',hairc:'#2b1d14',coat:'#fff3c9',shirt:'#EF9F27',steth:'#D4537E',balloon:1}),
surgeon:g=>man(g,{hair:'cap',hairc:'#1D9E75',coat:'#1D9E75',pants:'#1D9E75',mask:1,skin:'#c98f68'}),
cardio:g=>{man(g,{hair:'hijab',hairc:'#D4537E',coat:'#ffffff',shirt:'#F4C0D1',steth:'#A32D2D',dress:1});heart(g,'#E24B4A',.42,.62,.14,.28)},
elder:g=>man(g,{hair:'kufiya',hairc:'#eeeeee',beard:1,coat:'#8a7a63',pants:'#6b5c48',stick:1,skin:'#d9a27c'}),
wheelchair(g){const q=new T.Group();man(q,{coat:'#b5d4f4',pants:'#b5d4f4',hairc:'#4a3525'});q.position.set(0,.12,-.05);q.scale.set(.9,.85,.9);g.add(q);box(g,.56,.08,.5,'#2c4a73',0,.4,0);box(g,.56,.6,.07,'#2c4a73',0,.42,-.28);[-.33,.33].forEach(x=>{const t=add(g,new T.TorusGeometry(.3,.035,8,20),'#2c2c2c',x,.33,-.05);t.rotation.y=Math.PI/2})},
consultant:g=>man(g,{hairc:'#d8d8d8',beard:1,glasses:1,coat:'#ffffff',shirt:'#26215C',steth:'#2c2c2c',badge:'#EF9F27'}),
professor:g=>{man(g,{hair:'hijab',hairc:'#26215C',coat:'#26215C',dress:1,board:1,glasses:1,badge:'#EF9F27'});box(g,.62,.05,.62,'#26215C',0,1.55,-.03);box(g,.03,.2,.03,'#EF9F27',.28,1.38,.2)},
ambulance(g){box(g,1.25,.78,.8,'#ffffff',-.25,.18,0);box(g,.5,.52,.8,'#ffffff',.62,.18,0);box(g,1.77,.13,.82,'#E24B4A',0,.42,0);box(g,.06,.26,.66,'#8cc3ea',.7,.5,0);box(g,.2,.12,.5,'#378ADD',.1,.96,0);cross(g,-.35,.85,.42,.4);[-.55,.55].forEach(x=>[-.4,.4].forEach(z=>wheel(g,x,z)))},
moto(g){wheel(g,-.32,0,.2);wheel(g,.32,0,.2);box(g,.5,.18,.16,'#E24B4A',0,.28,0);box(g,.28,.26,.28,'#ffffff',-.28,.46,0);cross(g,-.28,.66,.15,.22);cyl(g,.025,.025,.45,'#777777',.28,.3,0,6);box(g,.05,.05,.4,'#2c2c2c',.27,.74,0)},
bus(g){box(g,2.7,1.15,.88,'#ffffff',0,.2,0);box(g,2.72,.2,.9,'#1D9E75',0,.42,0);for(let i=0;i<4;i++)box(g,.44,.36,.9,'#8cc3ea',-.95+i*.56,.78,0);box(g,.06,.5,.7,'#8cc3ea',1.34,.68,0);cross(g,1.05,1.05,.46,.4);[-.85,.85].forEach(x=>[-.42,.42].forEach(z=>wheel(g,x,z,.22)))},
heli(g){cyl(g,1.35,1.35,.05,'#54585f',0,0,0,28);[-.3,.3].forEach(x=>box(g,.12,.02,.9,'#ffffff',x,.05,0));box(g,.6,.02,.12,'#ffffff',0,.05,0);sph(g,.55,'#ffffff',.2,.95,0,1.35,.9,.9);sph(g,.42,'#8cc3ea',.55,1,0,1.1,.8,.95);box(g,1.3,.16,.16,'#E24B4A',-.95,1.02,0);box(g,.3,.5,.06,'#E24B4A',-1.5,1,0);cross(g,.05,1.15,.5,.45);cyl(g,.04,.04,.3,'#777777',.15,1.4,0,6);box(g,2.6,.03,.14,'#444444',.15,1.7,0);box(g,.14,.03,2.6,'#444444',.15,1.7,0);[-.35,.35].forEach(z=>box(g,1.2,.05,.06,'#777777',.15,.3,z));[-.2,.5].forEach(x=>[-.35,.35].forEach(z=>box(g,.05,.25,.05,'#777777',x,.32,z)))},
tree:g=>tree(g,0,0,1),
flowers(g){box(g,.86,.08,.86,'#7a5a38',0,0,0);['#E24B4A','#FAC775','#D4537E','#7F77DD','#ffffff'].forEach((c,i)=>{[0,1].forEach(j=>{const x=-.3+((i*2+j)%4)*.2,z=-.3+((i*3+j*5)%4)*.2;cyl(g,.015,.015,.22,'#3B6D11',x,.08,z,4);sph(g,.075,c,x,.34,z)})})},
path(g){[[-.24,-.24],[.24,-.22],[-.22,.24],[.25,.25]].forEach((p,i)=>box(g,.44,.06,.44,['#d9d2c3','#cbc3b1'][i%2],p[0],0,p[1]))},
bench(g){[-.3,.3].forEach(x=>box(g,.07,.26,.3,'#54585f',x,0,0));box(g,.84,.06,.36,'#b5764b',0,.26,0);box(g,.84,.26,.05,'#b5764b',0,.38,-.17)},
olive(g){cyl(g,.16,.3,.75,'#8a6a45',0,0,0,7);[[0,1.25,0,.6],[.45,1.05,.1,.42],[-.45,1.1,-.1,.45],[.1,1.05,-.42,.4],[-.1,1.05,.42,.38]].forEach((p,i)=>add(g,new T.IcosahedronGeometry(p[3],1),['#7d9a55','#8fae66'][i%2],p[0],p[1],p[2]));for(let i=0;i<8;i++)sph(g,.05,'#3f4d22',Math.cos(i*.8)*.62,1+(i%3)*.18,Math.sin(i*.8)*.55)},
lamp(g){cyl(g,.1,.13,.1,'#3d4a63',0,0,0,8);cyl(g,.035,.045,1.6,'#3d4a63',0,.1,0,8);sph(g,.15,'#FFE9A8',0,1.8,0);cyl(g,.02,.18,.1,'#3d4a63',0,1.92,0,8)},
cart(g){box(g,.8,.3,.45,'#c0583a',0,.3,0);[-.25,.25].forEach(x=>wheel(g,x,.26,.17));[-.36,.36].forEach(x=>cyl(g,.02,.02,.8,'#854F0B',x,.6,0,4));box(g,.95,.06,.65,'#FAC775',0,1.4,0);[-.22,0,.22].forEach(x=>{const t=add(g,new T.TorusGeometry(.11,.04,8,14),'#c98a3b',x,.74,.05);t.scale.y=1.25})},
orange:g=>orange(g,0,0),
fountain(g){cyl(g,.95,1,.28,'#d9d2c3',0,0,0,24);cyl(g,.82,.82,.04,'#5fb8e6',0,.27,0,24);cyl(g,.14,.2,.7,'#d9d2c3',0,.27,0,12);cyl(g,.45,.2,.14,'#d9d2c3',0,.9,0,18);cyl(g,.4,.4,.03,'#5fb8e6',0,1.04,0,18);for(let i=0;i<8;i++)sph(g,.06,'#bfe6fa',Math.cos(i*.785)*.55,.6-(i%2)*.15,Math.sin(i*.785)*.55);add(g,new T.ConeGeometry(.1,.45,10),'#bfe6fa',0,1.28,0)},
play(g){box(g,2.8,.05,1.8,'#f0dcae',0,0,0);[-1.15,-.2].forEach(x=>[-.35,.35].forEach(z=>{const m=add(g,new T.CylinderGeometry(.035,.035,1.25,6),'#E24B4A',x,.6,z*.6);m.rotation.x=-z*.8}));box(g,1,.06,.06,'#E24B4A',-.68,1.17,0);[-.9,-.45].forEach(x=>{[-.1,.1].forEach(k=>cyl(g,.01,.01,.75,'#777777',x+k,.42,0,4));box(g,.28,.05,.18,'#378ADD',x,.38,0)});box(g,.5,.9,.5,'#FAC775',.45,0,0);const s=box(g,1.25,.06,.42,'#1D9E75',1,.42,0);s.rotation.z=-.72;add(g,new T.ConeGeometry(.42,.4,4),'#7F77DD',.45,1.1,0).rotation.y=Math.PI/4},
monument(g){cyl(g,.85,.95,.2,'#d9d2c3',0,0,0,8);cyl(g,.45,.55,.7,'#efe9dc',0,.2,0,8);heart(g,'#E24B4A',0,1.65,0,1.25);const p=[[-.5,1.7],[-.2,1.7],[-.08,2],[.08,1.4],[.2,1.7],[.5,1.7]];for(let i=0;i<5;i++){const a=p[i],b=p[i+1],l=Math.hypot(b[0]-a[0],b[1]-a[1]),m=add(g,new T.BoxGeometry(l+.04,.06,.06),'#ffffff',(a[0]+b[0])/2,(a[1]+b[1])/2,.27);m.rotation.z=Math.atan2(b[1]-a[1],b[0]-a[0])}}};
Object.assign(MK,{
soap(g){for(let l=0;l<7;l++){const n=8-l,q=.36-l*.045;for(let i=0;i<n;i++){const a=i/n*6.283+l*.4,m=box(g,.16,.13,.1,['#f4efd9','#e6dfc0'][(i+l)%2],Math.cos(a)*q,l*.15,Math.sin(a)*q);m.rotation.y=-a}}box(g,.16,.13,.12,'#f4efd9',0,1.05,0)},
kunafa(g){cyl(g,.05,.12,.5,'#854F0B',0,0,0,8);cyl(g,.46,.46,.06,'#c9ccd2',0,.5,0,28);cyl(g,.41,.41,.07,'#f08a24',0,.55,0,28);for(let i=0;i<12;i++)sph(g,.035,'#6fa33a',Math.cos(i*2.4)*.07*Math.sqrt(i)*1.5,.63,Math.sin(i*2.4)*.07*Math.sqrt(i)*1.5)},
melon(g){box(g,1.6,.4,.75,'#b5764b',0,.32,0);[-.5,.5].forEach(x=>[-.38,.38].forEach(z=>wheel(g,x,z,.2)));for(let i=0;i<8;i++)sph(g,.2,['#2f7a32','#3f9440'][i%2],-.6+(i%4)*.4,.86+(i>3?.02:0),i>3?.18:-.18,1.15,1,1);sph(g,.19,'#3f9440',-.2,1.14,0,1.15,1,1);const m=add(g,new T.SphereGeometry(.2,14,8,0,Math.PI),'#E24B4A',.35,1.12,.05);m.rotation.y=.3},
tractor(g){box(g,.8,.4,.5,'#E24B4A',.3,.42,0);box(g,.6,.2,.6,'#E24B4A',-.35,.42,0);box(g,.05,.8,.5,'#2c2c2c',-.6,.6,0);box(g,.05,.8,.5,'#2c2c2c',-.05,.6,0);box(g,.75,.07,.66,'#FAC775',-.32,1.4,0);cyl(g,.04,.04,.5,'#444444',.5,.8,.1,6);[-.36,.36].forEach(z=>{wheel(g,-.4,z,.38);wheel(g,.5,z,.22)})},
press(g){cyl(g,.85,.9,.35,'#cbbf9f',0,0,0,24);cyl(g,.7,.7,.05,'#6d7a2c',0,.33,0,24);const m=add(g,new T.CylinderGeometry(.42,.42,.24,20),'#b3a57f',.33,.8,0);m.rotation.z=Math.PI/2;cyl(g,.06,.06,1.15,'#854F0B',0,.35,0,8);const b=add(g,new T.CylinderGeometry(.045,.045,1.7,8),'#854F0B',.35,.8,0);b.rotation.z=Math.PI/2;cyl(g,.15,.2,.42,'#d9a441',-.65,0,.7,12)},
green(g){const m=add(g,new T.CylinderGeometry(.85,.85,2.7,20,1,false,0,Math.PI),'#d4f1ee',0,.02,0);m.rotation.set(0,0,Math.PI/2);[-1.35,-.45,.45,1.35].forEach(x=>{const t=add(g,new T.TorusGeometry(.87,.03,6,20,Math.PI),'#7fa8a4',x,.02,0);t.rotation.y=Math.PI/2});box(g,.04,.9,.5,'#7fa8a4',1.36,0,0)},
lions(g){cyl(g,1.3,1.4,.16,'#d9d2c3',0,0,0,28);cyl(g,.2,.3,2.3,'#efe9dc',0,.16,0,10);sph(g,.24,'#efe9dc',0,2.6,0);for(let i=0;i<4;i++){const q=new T.Group();sph(q,.22,'#e0c48c',0,.3,0,1,.8,1.5);sph(q,.2,'#c79f58',0,.5,.3);sph(q,.13,'#e0c48c',0,.5,.43);[-.1,.1].forEach(x=>box(q,.08,.2,.09,'#e0c48c',x,0,.28));q.position.set(Math.sin(i*1.571)*.75,.16,Math.cos(i*1.571)*.75);q.rotation.y=i*1.571;g.add(q)}},
cafe(g){bld(g,1.7,1.5,.95,'#f3e3c8','#8a4b2a',{z:-.4,base:3});[0,1,2,3,4].forEach(i=>box(g,.34,.08,.6,i%2?'#ffffff':'#c0583a',-.68+i*.34,1.15,.3));[-.45,.45].forEach(x=>{cyl(g,.22,.22,.05,'#b5764b',x,.42,.6,14);cyl(g,.03,.03,.42,'#54585f',x,0,.6,6);cyl(g,.05,.04,.09,'#ffffff',x,.47,.6,10);[-.28,.28].forEach(k=>cyl(g,.09,.09,.26,'#8a4b2a',x+k*.9,0,.72,8))})},
gate(g){[-1.05,1.05].forEach(x=>{box(g,.75,2.1,.75,'#e3d2ac',x,0,0);for(let i=0;i<2;i++)box(g,.25,.22,.75,'#d6c396',x-.2+i*.4,2.1,0)});box(g,1.4,.75,.7,'#e3d2ac',0,1.55,0);const t=add(g,new T.TorusGeometry(.62,.12,8,18,Math.PI),'#cbb584',0,1,.33);t.scale.y=.95;[-.45,-.15,.15,.45].forEach(x=>box(g,.18,.2,.7,'#d6c396',x*1.2,2.3,0))},
lantern(g){cyl(g,.2,.26,.2,'#a3742a',0,0,0,6);cyl(g,.32,.2,.5,'#FFD67A',0,.2,0,6);cyl(g,.2,.32,.3,'#E24B4A',0,.7,0,6);for(let i=0;i<6;i++){const a=i*1.047;box(g,.04,.52,.04,'#a3742a',Math.sin(a)*.29,.2,Math.cos(a)*.29)}add(g,new T.ConeGeometry(.27,.35,6),'#a3742a',0,1.17,0);const t=add(g,new T.TorusGeometry(.1,.025,6,14),'#a3742a',0,1.42,0)},
star(g){cyl(g,.3,.38,.25,'#d9d2c3',0,0,0,8);cyl(g,.04,.05,.9,'#a3742a',0,.25,0,6);for(let i=0;i<7;i++){const m=add(g,new T.ConeGeometry(.11,.42,4),'#f2b92e',Math.sin(i*.8976)*.27,1.5+Math.cos(i*.8976)*.27,0);m.rotation.z=-i*.8976}sph(g,.17,'#FFE08A',0,1.5,0)},
wood(g){bld(g,1.6,1.4,1,'#ecd9b4','#7a5a2e',{z:-.35,base:3});box(g,1.1,.08,.45,'#b5764b',0,.42,.6);[-.45,.45].forEach(x=>box(g,.08,.42,.35,'#854F0B',x,0,.6));cyl(g,.07,.1,.26,'#c98a3b',-.3,.5,.6,8);sph(g,.09,'#c98a3b',0,.6,.6);[0,1,2].forEach(i=>{const m=add(g,new T.CylinderGeometry(.09,.09,.6,10),'#9a6b3a',.7,.1+(i===2?.16:0),.45+(i===2?.1:i*.2));m.rotation.z=Math.PI/2})},
vases(g){box(g,.85,.3,.45,'#b5764b',0,0,0);[['#2b7fc4',-.27,.55],['#1D9E75',0,.75],['#7F77DD',.27,.5]].forEach(p=>{sph(g,.14,p[0],p[1],.42,0,1,1.1,1);cyl(g,.05,.07,p[2]-.25,p[0],p[1],.5,0,12);cyl(g,.1,.05,.07,p[0],p[1],.25+p[2],0,12)})},
vine(g){[-.75,.75].forEach(x=>[-.75,.75].forEach(z=>cyl(g,.05,.06,1.5,'#854F0B',x,0,z,6)));for(let i=0;i<5;i++)box(g,1.8,.05,.07,'#854F0B',0,1.5,-.8+i*.4);for(let i=0;i<14;i++)add(g,new T.IcosahedronGeometry(.24,0),['#5b9a32','#76b545'][i%2],-.75+(i%5)*.37,1.62,-.7+(i%4)*.46);for(let i=0;i<7;i++)for(let j=0;j<5;j++)sph(g,.055,'#6a3d9a',-.65+(i%4)*.43+(j%2)*.07,1.42-j*.055,-.55+(i%3)*.52)},
pots(g){[['#b9623a',-.22,-.1,1],['#c97a4a',.22,-.12,.85],['#a5522e',.02,.25,.65]].forEach(p=>{const k=p[3];cyl(g,.12*k,.12*k,.06,p[0],p[1],0,p[2],12);sph(g,.24*k,p[0],p[1],.3*k,p[2],1,1.15,1);cyl(g,.12*k,.1*k,.2*k,p[0],p[1],.5*k,p[2],12);cyl(g,.16*k,.12*k,.05,p[0],p[1],.7*k,p[2],12)})},
boat(g){box(g,1.9,.36,.72,'#2b7fc4',0,.12,0);const f=add(g,new T.CylinderGeometry(.01,.5,.6,4),'#2b7fc4',1.18,.3,0);f.rotation.set(0,Math.PI/4,-Math.PI/2,'ZYX');box(g,1.95,.07,.78,'#ffffff',0,.46,0);box(g,.55,.5,.5,'#ffffff',-.5,.5,0);box(g,.65,.07,.6,'#E24B4A',-.5,1,0);cyl(g,.03,.03,1.3,'#854F0B',.35,.5,0,6);[-.7,0,.7].forEach(x=>box(g,.12,.13,.9,'#854F0B',x,0,0));for(let i=0;i<3;i++)sph(g,.1,'#EF9F27',.65+(i%2)*.18,.58,-.18+i*.18)},
camel(g){sph(g,.36,'#cf9f5b',0,.95,0,1.6,.9,.85);sph(g,.24,'#c08f4b',0,1.3,0,1,1.1,.9);[-.4,.4].forEach(x=>[-.16,.16].forEach(z=>cyl(g,.05,.06,.75,'#cf9f5b',x,0,z,7)));const n=add(g,new T.CylinderGeometry(.09,.13,.75,8),'#cf9f5b',.65,1.25,0);n.rotation.z=-.5;sph(g,.15,'#cf9f5b',.88,1.62,0,1.5,.9,.9);[-.07,.07].forEach(z=>box(g,.05,.1,.04,'#c08f4b',.78,1.72,z));box(g,.55,.1,.66,'#A32D2D',0,1.12,0);box(g,.5,.35,.68,'#E24B4A',0,.8,0)},
bedouin(g){const m=add(g,new T.CylinderGeometry(.95,.95,2.7,3),'#4a3a2e',0,.45,0);m.rotation.set(0,0,Math.PI/2);m.scale.set(.95,1,1);[-.9,0,.9].forEach(x=>box(g,.5,.62,.05,['#c0583a','#EF9F27'][Math.abs(x)>.1?0:1],x,0,.72));[-1.45,1.45].forEach(x=>cyl(g,.03,.03,1.4,'#854F0B',x,0,0,6))},
crates(g){[[-.22,0,-.1],[.24,0,-.12],[0,.32,-.1],[.05,0,.3]].forEach(p=>{box(g,.42,.26,.34,'#b5764b',...p);for(let i=0;i<6;i++)sph(g,.075,'#f28c1e',p[0]-.12+(i%3)*.12,p[1]+.29,p[2]-.07+(i>2?.14:0))})},
clock(g){box(g,1.3,.2,1.3,'#d8c49c',0,0,0);box(g,.95,2.9,.95,'#ead9b3',0,.2,0);box(g,1.1,.12,1.1,'#d8c49c',0,2.1,0);[[0,.49,0],[.49,0,Math.PI/2]].forEach(p=>{const c=add(g,new T.CylinderGeometry(.32,.32,.05,24),'#ffffff',p[0],2.65,p[1]);c.rotation.set(Math.PI/2,0,-p[2],'YXZ');if(p[2])c.rotation.set(0,0,Math.PI/2)});box(g,.04,.24,.03,'#222222',0,2.65,.53);box(g,.18,.04,.03,'#222222',.08,2.63,.53);box(g,1.1,.12,1.1,'#d8c49c',0,3.1,0);add(g,new T.ConeGeometry(.75,.75,4),'#1D9E75',0,3.6,0).rotation.y=Math.PI/4;box(g,.4,.75,.05,'#854F0B',0,.2,.48)},
anchor(g){cyl(g,.36,.42,.18,'#d9d2c3',0,0,0,10);cyl(g,.05,.05,1.05,'#2c4a73',0,.25,0,8);box(g,.55,.08,.08,'#2c4a73',0,1.05,0);const t=add(g,new T.TorusGeometry(.12,.035,8,16),'#2c4a73',0,1.42,0);const a=add(g,new T.TorusGeometry(.36,.05,8,18,Math.PI),'#2c4a73',0,.62,0);a.rotation.z=Math.PI;[-.36,.36].forEach(x=>add(g,new T.ConeGeometry(.1,.2,6),'#2c4a73',x,.7,0))},
light(g){cyl(g,.8,.95,.3,'#cbbf9f',0,0,0,16);for(let i=0;i<5;i++)cyl(g,.62-(i+1)*.06,.62-i*.06,.62,i%2?'#E24B4A':'#ffffff',0,.3+i*.62,0,18);cyl(g,.46,.46,.08,'#2c4a73',0,3.4,0,18);cyl(g,.22,.22,.4,'#FFE08A',0,3.48,0,12);add(g,new T.ConeGeometry(.38,.4,16),'#E24B4A',0,4.08,0);box(g,.3,.55,.1,'#854F0B',0,.3,.6)},
cannon(g){const m=add(g,new T.CylinderGeometry(.13,.2,1.3,14),'#3a3f47',.15,.62,0);m.rotation.z=-Math.PI/2+.18;sph(g,.2,'#3a3f47',-.5,.5,0);box(g,.95,.2,.36,'#854F0B',-.2,.24,0);[-.45,.15].forEach(x=>[-.24,.24].forEach(z=>wheel(g,x,z,.2)));[[-.75,.35],[-.6,.35],[-.68,.35]].forEach((p,i)=>sph(g,.09,'#3a3f47',p[0],i===2?.23:.09,p[1]))},
market(g){box(g,2.7,1.5,.6,'#e3d2ac',0,0,-.6);[-.9,0,.9].forEach((x,i)=>{const t=add(g,new T.TorusGeometry(.32,.06,6,14,Math.PI),'#cbb584',x,.8,-.29);box(g,.6,.8,.04,'#7a5a3a',x,0,-.29);box(g,.85,.06,.75,['#E24B4A','#1D9E75','#378ADD'][i],x,1.35,.05).rotation.x=.25;box(g,.7,.35,.4,'#b5764b',x,0,.35);for(let k=0;k<6;k++)sph(g,.08,[['#EF9F27','#E24B4A'],['#639922','#FAC775'],['#A32D2D','#d9a441']][i][k%2],x-.22+(k%3)*.22,.4,.27+(k>2?.17:0))})}});
// بنايات المشاريع: الشكل والألوان والرمز من data.json، بدون كود لكل بناية
const TOP={cross:(g,x,y,z)=>cross(g,x,y+.55,z,1.1),heart:(g,x,y,z)=>heart(g,'#E24B4A',x,y+.55,z,.95),drop:(g,x,y,z)=>{sph(g,.3,'#d8343a',x,y+.32,z);add(g,new T.ConeGeometry(.27,.55,14),'#d8343a',x,y+.72,z)},
pill:(g,x,y,z)=>{const q=new T.Group();cyl(q,.2,.2,.4,'#ffffff',0,0,0,14);cyl(q,.2,.2,.4,'#E24B4A',0,-.4,0,14);sph(q,.2,'#ffffff',0,.4,0);sph(q,.2,'#E24B4A',0,-.4,0);q.rotation.z=-.8;q.position.set(x,y+.5,z);g.add(q)},
flask:(g,x,y,z)=>{cyl(g,.1,.4,.6,'#5DCAA5',x,y,z,16);cyl(g,.1,.1,.3,'#d5efe6',x,y+.6,z,14);cyl(g,.15,.15,.06,'#d5efe6',x,y+.9,z,14)},
leaf:(g,x,y,z)=>{cyl(g,.03,.03,.5,'#3B6D11',x,y,z,6);[-1,1].forEach(k=>{const m=sph(g,.28,k>0?'#76b545':'#5b9a32',x+k*.22,y+.62,z,.55,1.25,.3);m.rotation.z=-k*.7})},
book:(g,x,y,z)=>{[-1,1].forEach(k=>{const m=box(g,.6,.08,.75,'#534AB7',x+k*.3,y+.2,z);m.rotation.z=k*.28;const p=box(g,.55,.06,.68,'#ffffff',x+k*.29,y+.28,z);p.rotation.z=k*.28})},
cap:(g,x,y,z)=>{cyl(g,.28,.28,.22,'#26215C',x,y,z,14);box(g,.9,.07,.9,'#26215C',x,y+.22,z).rotation.y=.6;box(g,.04,.35,.04,'#EF9F27',x+.42,y-.02,z+.2);sph(g,.06,'#EF9F27',x,y+.31,z)},
bone:(g,x,y,z)=>{const q=new T.Group();cyl(q,.1,.1,.8,'#fffdf2',0,-.4,0,12);[-1,1].forEach(a=>[-1,1].forEach(b=>sph(q,.16,'#fffdf2',a*.12,b*.45,0)));q.rotation.z=.75;q.position.set(x,y+.5,z);g.add(q)},
eye:(g,x,y,z)=>{sph(g,.42,'#ffffff',x,y+.42,z,1.25,1,.8);sph(g,.21,'#378ADD',x,y+.42,z+.23,1,1,.6);sph(g,.11,'#1b1b1b',x,y+.42,z+.34,1,1,.5)},
bear:(g,x,y,z)=>{const c='#c98a4b';sph(g,.28,c,x,y+.26,z);sph(g,.24,c,x,y+.68,z);[-1,1].forEach(k=>{sph(g,.09,c,x+k*.18,y+.88,z);sph(g,.1,c,x+k*.27,y+.34,z+.08);sph(g,.12,c,x+k*.17,y+.08,z+.2);sph(g,.03,'#222222',x+k*.08,y+.73,z+.22)});sph(g,.1,'#f0d3a8',x,y+.62,z+.19);sph(g,.035,'#222222',x,y+.65,z+.28)},
gear:(g,x,y,z)=>{const q=new T.Group();const m=add(q,new T.CylinderGeometry(.33,.33,.16,20),'#8fa3c0',0,0,0);m.rotation.x=Math.PI/2;for(let i=0;i<8;i++){const b=add(q,new T.BoxGeometry(.16,.18,.16),'#8fa3c0',Math.cos(i*.785)*.38,Math.sin(i*.785)*.38,0);b.rotation.z=i*.785-Math.PI/2}const h=add(q,new T.CylinderGeometry(.13,.13,.18,16),'#EF9F27',0,0,0);h.rotation.x=Math.PI/2;q.position.set(x,y+.5,z);g.add(q)},
lungs:(g,x,y,z)=>{cyl(g,.06,.06,.45,'#f7c9cf',x,y+.55,z,10);[-1,1].forEach(k=>{const m=sph(g,.27,'#ED7F92',x+k*.27,y+.38,z,.8,1.35,.7);m.rotation.z=k*.18})},
brain:(g,x,y,z)=>{[-1,1].forEach(k=>{[[.16,.4,.12],[.18,.5,-.14],[.2,.3,-.05],[.14,.32,.2],[.13,.58,.03]].forEach(p=>sph(g,.2,'#ED93B1',x+k*p[0],y+p[1],z+p[2]))});cyl(g,.07,.1,.2,'#D4537E',x,y,z,8)},
dna:(g,x,y,z)=>{for(let i=0;i<9;i++){const a=i*.65,c=Math.cos(a)*.26,d=Math.sin(a)*.26,h=y+.08+i*.12;sph(g,.075,'#378ADD',x+c,h,z+d);sph(g,.075,'#E24B4A',x-c,h,z-d);const m=add(g,new T.CylinderGeometry(.02,.02,.5,5),'#ffffff',x,h,z);m.rotation.set(Math.PI/2,0,0);m.rotation.set(0,-a,Math.PI/2)}}};
const STY={step(g,c,f,t){bld(g,2.6,1.6,1.7,c,f,{base:.6,door:0});box(g,1.4,.7,1.1,c,.45,1.75,-.15);box(g,1.5,.12,1.2,f,.45,2.45,-.15);box(g,.6,1,.06,f,-.1,0,.88);box(g,1.1,.08,.45,f,-.1,1.12,1);t(.45,2.57,-.15)},
dome(g,c,f,t){bld(g,2.6,1.9,2.4,c,f,{base:.95});const m=add(g,new T.SphereGeometry(.95,20,10,0,Math.PI*2,0,Math.PI/2),f,0,2.05,0);m.scale.y=.75;t(0,2.72,0)},
twin(g,c,f,t){bld(g,1.5,3.4,2.1,c,f,{x:-1.05,z:-.2});bld(g,1.5,2.6,2.1,c,f,{x:1.05,z:-.2});box(g,.8,.6,1.1,'#9cc9ea',0,1.3,-.2);t(-1.05,3.56,-.2)},
tall(g,c,f,t){box(g,2.7,.5,2.6,f,0,0,0);bld(g,2.1,4.4,2,c,f,{base:1.2});box(g,.7,1.1,.08,'#9cc9ea',0,.1,1.3);t(0,4.56,0)},
barrel(g,c,f,t){box(g,2.6,1,1.7,c,0,0,0);const m=add(g,new T.CylinderGeometry(.85,.85,2.7,22,1,false,0,Math.PI),f,0,1,0);m.rotation.z=Math.PI/2;[-.85,.85].forEach(x=>box(g,.45,.42,.05,'#8cc3ea',x,.38,.86));box(g,.55,.85,.06,'#54585f',0,0,.87);t(0,1.82,0)},
plant(g,c,f,t){bld(g,2.5,1.7,2.2,c,f,{x:-.55,base:.75});[0,1,2].forEach(i=>{const m=add(g,new T.CylinderGeometry(.42,.42,.8,3),f,-1.35+i*.8,1.98,.2);m.rotation.set(Math.PI/2,0,0)});[.95,1.5].forEach((x,i)=>{cyl(g,.27,.27,1.5+i*.5,'#d5dbe3',x,0,-.45,16);sph(g,.27,'#d5dbe3',x,1.5+i*.5,-.45,1,.5,1)});cyl(g,.3,.3,1,'#ffffff',1.2,0,.55,16);cyl(g,.32,.32,.12,f,1.2,1,.55,16);t(-.55,1.86,-.7)},
college(g){MK.college(g)}};
for(const i of IT)if(i.model)MK[i.id]=g=>STY[i.model.style](g,i.model.wall,i.model.roof,(x,y,z)=>TOP[i.model.top]&&TOP[i.model.top](g,x,y,z));
const GEO={};for(const i of IT){const g=new T.Group();if(MK[i.id])MK[i.id](g);else box(g,i.w*.8,1,i.d*.8,'#b3b3b3',0,0,0);GEO[i.id]=bake(g).geometry}
const px=a=>(a-34.93)*7.4,pz=b=>(31.75-b)*7.4;
const sh=new T.Shape();OUT.forEach((o,i)=>sh[i?'lineTo':'moveTo'](px(o[0]),-pz(o[1])));
{const m=add(map,new T.ExtrudeGeometry(sh,{depth:.7,bevelEnabled:true,bevelSize:.08,bevelThickness:.08,bevelSegments:2}),'#a9cf7a',0,-.78,0);m.rotation.x=-Math.PI/2;const s=add(map,new T.CylinderGeometry(40,40,.2,48),'#8cc7ea',0,-1,0);s.castShadow=false}

const pins=CT.map((c,i)=>{const g=new T.Group();g.position.set(px(c.lon),0,pz(c.lat));map.add(g);const off=new T.Group(),on=new T.Group();g.add(off,on);
cyl(off,.2,.2,.08,'#8d9197',0,0,0,16);cyl(on,.42,.42,.08,'#EF9F27',0,0,0,20);box(on,.3,.8,.28,'#eeedfe',0,.08,0);box(on,.36,.06,.34,'#534AB7',0,.88,0);box(on,.26,.4,.26,'#fdeeee',.27,.08,.03);box(on,.3,.05,.3,'#E24B4A',.27,.48,.03);
const d=document.createElement('button');d.className='lb';d.textContent=c[L];d.style.transform='translate('+(c.label==='l'?'calc(-100% - 12px)':'12px')+',-60%)';d.onclick=()=>pick(i);$('labels').append(d);return{g,off,on,d}});
for(let i=0;i<CT.length-1;i++){const a=pins[i].g.position,b=pins[i+1].g.position,n=Math.max(2,Math.round(a.distanceTo(b)/.28));pins[i].road=[];for(let k=1;k<n;k++)pins[i].road.push(box(map,.1,.04,.1,'#534AB7',a.x+(b.x-a.x)*k/n,0,a.z+(b.z-a.z)*k/n))}

// صور القائمة من نفس الموديلات
const TH={};{const s=new T.Scene();lights(s);const c=new T.PerspectiveCamera(28,1,.1,100);R.setPixelRatio(1);R.setSize(144,144,false);R.setClearColor(0,0);for(const i of IT){const m=new T.Mesh(GEO[i.id],VM);s.add(m);GEO[i.id].computeBoundingSphere();const b=GEO[i.id].boundingSphere,d=b.radius/Math.sin(14*Math.PI/180);c.position.set(b.center.x+d*.42,b.center.y+d*.34,b.center.z+d*.84);c.lookAt(b.center);R.render(s,c);TH[i.id]=R.domElement.toDataURL();s.remove(m)}R.setPixelRatio(PR)}
// ---- الحالة
let hours=Math.max(0,+Q.get('hours')||0),lay=Object.fromEntries(CT.map(c=>[c.id,[]])),ci=0,mode='city',cat='build',tool=null,act=null,moving=false,yaw=.5,pit=.62,zoom=1,tx=0,tz=0;const objs=new T.Group(),anim=[];city.add(objs);
const reduce=matchMedia('(prefers-reduced-motion: reduce)').matches;
const nOpen=()=>Math.min(CT.length,1+Math.floor(hours/HC)),list=()=>lay[CT[ci].id],fmt=h=>String(Math.ceil(h*10)/10),hrs=h=>{const n=Math.ceil(h*10)/10;return L==='en'?n+' h':n===1?'ساعة':n===2?'ساعتين':n>=3&&n<=10?n+' ساعات':n+' ساعة'};
const dim=o=>{const i=byId[o.item];return o.r%2?[i.d,i.w]:[i.w,i.d]};
const fits=(o,skip)=>{const[w,d]=dim(o);if(o.x<G.x_min||o.x+w>G.x_max||o.z<G.z_min||o.z+d>G.z_max)return false;const car=byId[o.item].cat==='move'||byId[o.item].cat==='people';if(!car&&o.z<=G.road_z[1]&&o.z+d>G.road_z[0])return false;return!list().some(q=>{if(q===skip)return false;const[a,b]=dim(q);return o.x<q.x+a&&q.x<o.x+w&&o.z<q.z+b&&q.z<o.z+d})};
// أقرب مكان فاضي حوالين الكبسة (لحد 3 مربعات)
const near=(o,skip)=>{let b=null,bd=99;for(let i=-3;i<=3;i++)for(let j=-3;j<=3;j++){const q={...o,x:o.x+i,z:o.z+j},d=i*i+j*j;if(d<bd&&fits(q,skip)){b=q;bd=d}}return b};
const setPos=(m,o)=>{const[w,d]=dim(o);m.position.set(o.x+w/2,o.z<=G.road_z[1]&&o.z>=G.road_z[0]?.06:0,o.z+d/2);m.rotation.y=-o.r*Math.PI/2};
function rebuild(){objs.clear();for(const o of list()){const m=new T.Mesh(GEO[o.item],VM);m.castShadow=m.receiveShadow=true;m.userData.o=o;setPos(m,o);objs.add(m)}}
const meshOf=o=>objs.children.find(m=>m.userData.o===o);
let tmr;const changed=()=>{clearTimeout(tmr);const id=CT[ci].id;tmr=setTimeout(()=>send('layout.changed',{city:id,items:lay[id]}),400)};
const ring=new T.Mesh(new T.PlaneGeometry(1,1),new T.MeshBasicMaterial({color:'#ffb020',transparent:true,opacity:.55,depthWrite:false}));ring.rotation.x=-Math.PI/2;ring.position.y=.09;ring.visible=false;city.add(ring);
const grid=new T.Group();{const mt=new T.LineBasicMaterial({color:'#ffffff',transparent:true,opacity:.35}),p=[];for(let x=G.x_min;x<=G.x_max;x++)p.push(x,.075,G.z_min,x,.075,G.z_max);for(let z=G.z_min;z<=G.z_max;z++)p.push(G.x_min,.075,z,G.x_max,.075,z);const g=new T.BufferGeometry();g.setAttribute('position',new T.Float32BufferAttribute(p,3));grid.add(new T.LineSegments(g,mt));city.add(grid)}
const say=t=>{$('msg').textContent=t};
const showRing=(o,ok=true)=>{const[w,d]=dim(o);ring.scale.set(w,d,1);ring.position.x=o.x+w/2;ring.position.z=o.z+d/2;ring.material.color.set(ok?'#ffb020':'#E24B4A');ring.visible=true};
const here=i=>!i.city||i.city===CT[ci].id;
function status(){const n=IT.filter(i=>i.hours>hours&&(!i.city||i.city===CT[nOpen()-1].id)).sort((a,b)=>a.hours-b.hours)[0],o=nOpen();$('hv').textContent=hrs(hours);$('nx').textContent=n?TX.next+n[L]+TX.after+hrs(n.hours-hours):TX.all;
$('nc').textContent=o>=CT.length?TX.lastC:TX.nc+CT[o][L]+TX.lf+hrs(o*HC-hours);$('bar').style.width=(o>=CT.length?1:(hours-(o-1)*HC)/HC)*100+'%';
const g=mode==='city'&&ci<o-1;$('go').style.display=g?'':'none';if(g)$('go').textContent=TX.go+CT[ci+1][L]}
const pjN=()=>new Set(list().filter(o=>byId[o.item].project).map(o=>o.item)).size,pjAll=()=>IT.filter(i=>i.project&&i.city===CT[ci].id).length;
const pjText=()=>TX.pj+CT[ci]['project_'+L]+' ('+pjN()+' / '+pjAll()+')';
function pjBanner(){const C=CT[ci];$('bt').textContent=TX.pdone+C['project_'+L];$('bn').textContent=C[L];$('bi').src=TH[C.id+'_p1'];$('by').textContent=TX.ok;$('bl').style.display='none';$('ban').style.display='flex';$('by').onclick=()=>{$('ban').style.display='none'}}
function banner(){$('by').onclick=goNew;const i=nOpen()-1,C=CT[i],n=IT.find(x=>x.city===C.id&&x.project);$('bt').textContent=TX.opened+C[L];$('bn').textContent=TX.newIn+C['project_'+L];$('bl').style.display='';$('bi').src=n?TH[n.id]:'';$('by').textContent=TX.go+C[L];$('bl').textContent=TX.later;$('ban').style.display='flex'}
const goNew=()=>{$('ban').style.display='none';openCity(nOpen()-1);cat='special';ui()};$('bl').onclick=()=>{$('ban').style.display='none'};$('go').onclick=()=>openCity(ci+1);
function cards(){const f=$('items');f.innerHTML='';for(const i of IT.filter(i=>i.cat===cat&&here(i)).sort((a,b)=>a.hours-b.hours)){const b=document.createElement('button'),lock=i.hours>hours;b.className='it'+(lock?' lock':'');b.setAttribute('aria-pressed',tool===i.id);const im=new Image();im.src=TH[i.id];im.alt='';const s=document.createElement('span');s.textContent=i[L];b.append(im,s);const e=document.createElement('em');if(lock){e.innerHTML='<svg width="11" height="12" viewBox="0 0 11 12" aria-hidden="true"><rect y="5" width="11" height="7" rx="1.5" fill="currentColor"/><path d="M2.5 5V3.5a3 3 0 0 1 6 0V5" fill="none" stroke="currentColor" stroke-width="1.6"/></svg> ';e.append(hrs(i.hours));b.append(e)}
b.onclick=()=>{act=null;moving=false;if(lock){tool=null;ui();say(TX.left+hrs(i.hours-hours)+TX.toOpen+i[L]);return}tool=tool===i.id?null:i.id;ui()};f.append(b)}}
function ui(){const c=mode==='city';city.visible=c;map.visible=!c;$('labels').style.display=c?'none':'';$('panel').style.display=c&&!act?'':'none';$('edit').style.display=c&&act?'flex':'none';$('mode').textContent=c?TX.map:TX.back;grid.visible=!!tool||moving;ring.visible=!!act;if(act)showRing(act);
for(const k in lands)lands[k].visible=k===CT[ci].id;status();$('ttl').textContent=c?CT[ci][L]:TX.title;
if(c){const s=$('items').scrollLeft;cards();$('items').scrollLeft=s;[...$('cats').children].forEach(b=>b.setAttribute('aria-pressed',b.dataset.c===cat));say(tool?TX.tap+byId[tool][L]:act?(moving?TX.mvto:byId[act.item][L]):pjText())}
else{const n=nOpen();pins.forEach((q,j)=>{const o=j<n,k=lay[CT[j].id].length;q.on.visible=o;q.on.scale.y=clamp(.25+k/16,.25,1.5);q.off.visible=!o;(q.road||[]).forEach(m=>m.visible=j<n-1);q.d.classList.toggle('lock',!o)});say(n+TX.of+CT.length+TX.open+(L==='ar'?'، ':'. ')+TX.city)}}
function openCity(i){if(i<nOpen()&&i!==ci)cat='special';if(i>=nOpen()){say(CT[i][L]+TX.cityLock+hrs(i*HC));return}ci=i;setMode('city');rebuild()}
function pick(i){openCity(i)}
function setMode(m){mode=m;tool=act=null;moving=false;zoom=1;tx=tz=0;yaw=m==='city'?.5:.12;pit=m==='city'?.62:.95;ui()}
CFG.categories.forEach(c=>{const b=document.createElement('button');b.textContent=c[L];b.dataset.c=c.id;b.onclick=()=>{cat=c.id;tool=null;$('items').scrollLeft=0;ui()};$('cats').append(b)});
$('mode').onclick=()=>setMode(mode==='city'?'map':'city');
$('rot').textContent=TX.rot;$('mv').textContent=TX.mv;$('del').textContent=TX.del;$('ok').textContent=TX.ok;
$('rot').onclick=()=>{const o=near({...act,r:(act.r+1)%4},act);if(o){Object.assign(act,o);setPos(meshOf(act),act);showRing(act);changed()}else say(TX.busy)};
$('mv').onclick=()=>{moving=true;ui()};$('ok').onclick=()=>{act=null;moving=false;ui()};
$('del').onclick=()=>{list().splice(list().indexOf(act),1);objs.remove(meshOf(act));act=null;ui();changed()};
function setState(p){if(p.hours!==undefined)hours=Math.max(0,+p.hours||0);const grew=p.prevHours!==undefined&&Math.floor(hours/HC)>Math.floor(p.prevHours/HC)&&hours<(CT.length)*HC;if(p.cities)for(const c of CT)lay[c.id]=(p.cities[c.id]||[]).filter(o=>byId[o.item]&&[o.x,o.z,o.r].every(Number.isInteger)).slice(0,CFG.max_items_per_city).map(o=>({item:o.item,x:o.x,z:o.z,r:o.r&3}));if(p.city){const i=CT.findIndex(c=>c.id===p.city);if(i>=0&&i<nOpen())ci=i}act=tool=null;rebuild();ui();if(grew)banner()}
addEventListener('message',e=>{const m=e.data;if(!m||m.target!=='city-journey')return;const p=m.payload||{};if(m.type==='state.set')setState(p);if(m.type==='map.open')setMode('map');if(m.type==='snapshot.get')snapshot();if(m.type==='city.open'){const i=CT.findIndex(c=>c.id===p.id);if(i>=0)openCity(i)}});
// صورة صغيرة للمدينة الحالية لبطاقة البروفايل
function snapshot(){const g=grid.visible,ri=ring.visible,c=city.visible,mp=map.visible,w=640,h=360,k=new T.PerspectiveCamera(30,w/h,.1,300);grid.visible=ring.visible=false;city.visible=true;map.visible=false;for(const q in lands)lands[q].visible=q===CT[ci].id;k.position.set(15,17,27);k.lookAt(0,-.5,1.5);R.setPixelRatio(1);R.setSize(w,h,false);R.render(S,k);const image=R.domElement.toDataURL('image/jpeg',.8);R.setPixelRatio(PR);W=H=0;grid.visible=g;ring.visible=ri;city.visible=c;map.visible=mp;send('journey.snapshot',{city:CT[ci].id,items:list().length,image})}
if(DEMO){$('demo').style.display='';$('demo').textContent=TX.demo;$('demo').onclick=()=>{const o=nOpen();hours+=5;ui();if(nOpen()>o)banner()}}
// ---- لمس: إصبع يلف، إصبعين زوم وتحريك، كبسة تحط أو تختار
const cv=$('c'),pt=new Map(),ray=new T.Raycaster(),gp=new T.Plane(new T.Vector3(0,1,0),0);let pd=0,pc=null,down=null;
const cell=(e,it,r)=>{ray.setFromCamera(new T.Vector2(e.clientX/W*2-1,1-e.clientY/H*2),cam);const v=new T.Vector3();if(!ray.ray.intersectPlane(gp,v))return null;const[w,d]=dim({item:it,r});return{x:Math.round(v.x-w/2),z:Math.round(v.z-d/2)}};
cv.addEventListener('pointerdown',e=>{try{cv.setPointerCapture(e.pointerId)}catch(_){}pt.set(e.pointerId,[e.clientX,e.clientY]);pd=0;pc=null;down=pt.size===1?[e.clientX,e.clientY]:null});
const pan=(dx,dy)=>{const k=.03*zoom;tx=clamp(tx-(dx*Math.cos(yaw)+dy*Math.sin(yaw))*k,-11,11);tz=clamp(tz-(-dx*Math.sin(yaw)+dy*Math.cos(yaw))*k,-9,9)};
cv.addEventListener('pointermove',e=>{const o=pt.get(e.pointerId);if(!o){if(tool&&e.pointerType==='mouse'){const c=cell(e,tool,0);if(c){const q={item:tool,...c,r:0};showRing(q,fits(q))}}return}
const dx=e.clientX-o[0],dy=e.clientY-o[1];if(pt.size===1&&(!down||Math.hypot(e.clientX-down[0],e.clientY-down[1])>8)){down=null;if(e.buttons===2)pan(dx,dy);else{yaw-=dx*.008;pit=clamp(pit+dy*.006,.2,1.45)}}pt.set(e.pointerId,[e.clientX,e.clientY]);
if(pt.size===2){const[a,b]=[...pt.values()],d=Math.hypot(a[0]-b[0],a[1]-b[1]),m=[(a[0]+b[0])/2,(a[1]+b[1])/2];if(pd)zoom=clamp(zoom*pd/d,.3,1.6);if(pc)pan(m[0]-pc[0],m[1]-pc[1]);pd=d;pc=m}});
const up=e=>{pt.delete(e.pointerId);pd=0;pc=null};cv.addEventListener('pointercancel',up);
cv.addEventListener('pointerup',e=>{up(e);if(!down||mode!=='city')return;down=null;
const hit=()=>{ray.setFromCamera(new T.Vector2(e.clientX/W*2-1,1-e.clientY/H*2),cam);return ray.intersectObjects(objs.children)[0]};
if(tool){const h=hit();if(h){tool=null;act=h.object.userData.o;ui();return}}
if(tool||moving){const it=tool||act.item,r=tool?0:act.r,at=cell(e,it,r);if(!at)return;const want={item:it,...at,r},o=near(want,moving?act:null)||want,c={x:o.x,z:o.z};if(tool&&list().length>=CFG.max_items_per_city){say(TX.full);return}if(!fits(o,moving?act:null)){showRing(o,false);say(TX.busy);return}
if(moving){Object.assign(act,c);setPos(meshOf(act),act);moving=false;ui();changed();return}
list().push(o);const m=new T.Mesh(GEO[it],VM);m.castShadow=m.receiveShadow=true;m.userData.o=o;setPos(m,o);objs.add(m);if(!reduce)anim.push({m,t:0});const was=pjN()-(list().filter(q=>q.item===it).length===1&&byId[it].project?1:0);tool=null;act=o;ui();say(TX.placed+byId[it][L]);changed();if(byId[it].project&&was<pjAll()&&pjN()===pjAll()){send('project.completed',{city:CT[ci].id});pjBanner()}return}
const h=hit();act=h?h.object.userData.o:null;ui()});
cv.addEventListener('wheel',e=>{e.preventDefault();zoom=clamp(zoom*(1+e.deltaY*.001),.3,1.6)},{passive:false});cv.addEventListener('contextmenu',e=>e.preventDefault());
const v=new T.Vector3();let last=0;
function frame(t){requestAnimationFrame(frame);if(document.hidden||t-last<30)return;const dt=Math.min(.05,(t-last)/1000);last=t;
if(innerWidth!==W||innerHeight!==H){W=innerWidth;H=innerHeight;R.setSize(W,H,false);cam.aspect=W/H;cam.updateProjectionMatrix()}
for(let i=anim.length-1;i>=0;i--){const a=anim[i];a.t+=dt/.45;const k=clamp(a.t);a.m.scale.setScalar(k>=1?1:Math.max(.01,1+2.2*Math.pow(k-1,3)+1.2*Math.pow(k-1,2)));if(k>=1)anim.splice(i,1)}
if(!reduce&&mode==='city')objs.children.forEach((m,i)=>{const o=m.userData.o,c=byId[o.item].cat;if(c==='people')m.position.y=(o.z<=G.road_z[1]&&o.z>=G.road_z[0]?.06:0)+Math.abs(Math.sin(t/420+i*1.7))*.05});
const c=mode==='city',half=c?10.5:7.6,d=half/Math.tan(cam.fov*Math.PI/360)*(c?Math.max(1.12,1/cam.aspect):Math.max(1.05,.74/cam.aspect))*zoom,ty=c?(H>W?-2.2:-3):0,cz=c?1+tz:(H>W?0:-.6)+tz;
cam.position.set(tx+Math.sin(yaw)*Math.cos(pit)*d,ty+Math.sin(pit)*d,cz+Math.cos(yaw)*Math.cos(pit)*d);cam.lookAt(tx,ty,cz);R.render(S,cam);
if(!c)pins.forEach(p=>{v.copy(p.g.position);v.y=.25;v.project(cam);p.d.style.left=(v.x+1)/2*W+'px';p.d.style.top=(1-v.y)/2*H+'px'})}
ui();requestAnimationFrame(frame);send('journey.ready',{hours});
window.__j={setState,setMode,openCity,lay,S};
})();
