// "Break-it" lab: Predict, Observe, Explain. المحتوى من ملف JSON، والقلب والـECG محاكاة حيّة بالكود.
(async()=>{
const Q=new URLSearchParams(location.search),AR=Q.get('lang')==='ar',$=i=>document.getElementById(i);
const U=AR?{next:'التالي',back:'رجوع',slow:'حركة بطيئة',norm:'سرعة عادية',fin:'إنهاء',hidden:'القلب مخفي',rep:'إصلاح',nextEcg:'التخطيط التالي',err:'تعذّر تحميل الدرس.'}:{next:'Next',back:'Back',slow:'Slow motion',norm:'Normal speed',fin:'Finish',hidden:'Heart hidden',rep:'Repair',nextEcg:'Next ECG',err:'The lesson could not load.'};
for(const[k,v]of[['primary','--p'],['onPrimary','--op'],['background','--bg'],['surface','--s'],['text','--t'],['muted','--m'],['border','--b']]){const c=Q.get(k);if(/^[0-9a-f]{6}$/i.test(c||''))document.documentElement.style.setProperty(v,'#'+c)}
const send=(type,payload={})=>{const m={source:'break-it-lab',type,payload};try{window.LabBridge&&window.LabBridge.postMessage(JSON.stringify(m))}catch(e){}if(parent!==window)parent.postMessage(m,'*')};
// حركة أقل: لا نبض متحرّك ولا وميض، والتخطيط يُكتب في مكانه بدل أن ينزلق.
const RM=Q.get('motion')==='reduce'||matchMedia('(prefers-reduced-motion: reduce)').matches;
const name=(Q.get('lesson')||'conduction').replace(/[^a-z0-9_-]/gi,'');let D;
try{D=window.LAB_DATA||await(await fetch(name+'.json')).json();if(!D.steps.length)throw 0}catch(e){$('body').textContent=U.err;send('lab.error',{reason:'data'});return}
// ---------- المحاكاة ----------
const H={pr:.16,t:0,p:[],q:[],sa:75,link:true,atria:'sinus',nextP:.4,wait:null,esc:1e9,lastQ:0,n:0};
const AFI=[.44,.61,.38,.55,.71,.4,.5,.66,.36,.58,.47,.69];
function setup(s={},keep){H.sa=s.sa===undefined?75:s.sa;H.link=s.link!==false;H.atria=s.atria||'sinus';H.pr=s.pr||.16;if(!keep||!H.link)H.wait=null;H.i=0;H.count=0;H.mark=keep?H.t+.2:-1;
 H.nextP=H.sa&&H.atria==='sinus'?H.t+(keep?60/H.sa*.7:.4):1e9;H.nextAF=H.atria==='af'?H.t+.35:1e9;
 H.esc=!H.link?H.t+6.5:(!H.sa&&H.atria==='sinus')?H.t+3:1e9;if(!keep){H.p=[];H.q=[];H.lastQ=H.t}}
const beat=(t,w)=>{H.q.push({t,w});H.lastQ=t;H.n++;if(t>H.mark)H.count++};
function step(dt){const e=H.t+dt;while(true){const c=[[H.nextP,0],[H.wait??1e9,1],[H.nextAF,2],[H.esc,3]].sort((a,b)=>a[0]-b[0])[0];if(c[0]>e)break;H.t=c[0];
 if(c[1]===0){H.p.push(H.t);H.nextP+=60/H.sa;if(H.link)H.wait=H.t+H.pr}
 else if(c[1]===1){beat(H.t,0);H.wait=null}
 else if(c[1]===2){if(H.link)beat(H.t,0);H.nextAF+=AFI[H.i++%AFI.length]}
 else{beat(H.t,H.link?0:1);H.esc+=H.link?1.2:1.85}}
 H.t=e;const old=e-14;H.p=H.p.filter(x=>x>old);H.q=H.q.filter(x=>x.t>old)}
const g=(d,c,w,h)=>h*Math.exp(-((d-c)**2)/(2*w*w));
function volt(t){let v=0;for(const p of H.p){const d=t-p;if(d>-.1&&d<.2)v+=g(d,.05,.024,.17)}
 for(const q of H.q){const d=t-q.t;if(d>-.15&&d<.75)v+=q.w?g(d,.05,.032,.9)-g(d,.15,.04,.35)-g(d,.4,.06,.3):g(d,.012,.008,-.1)+g(d,.036,.011,1)+g(d,.064,.01,-.25)+g(d,.3,.045,.27)}
 if(H.atria==='af'&&t>H.afFrom)v+=.045*Math.sin(t*43)+.035*Math.sin(t*59+1)+.02*Math.sin(t*35);return v}
const cv=$('ecg'),x=cv.getContext('2d');
function ecg(){const w=cv.clientWidth,h=cv.clientHeight,d=Math.min(devicePixelRatio||1,2);if(cv.width!==Math.round(w*d)||cv.height!==Math.round(h*d)){cv.width=Math.round(w*d);cv.height=Math.round(h*d)}
 x.setTransform(d,0,0,d,0,0);x.clearRect(0,0,w,h);const mm=Math.max(3.4,w/190),s=25*mm;x.lineWidth=1;for(let k=0,i=w;i>0;i-=mm,k++){x.strokeStyle=k%5?'#f8dcd8':'#efb3ab';x.beginPath();x.moveTo(i,0);x.lineTo(i,h);x.stroke()}for(let k=0,j=h;j>0;j-=mm,k++){x.strokeStyle=k%5?'#f8dcd8':'#efb3ab';x.beginPath();x.moveTo(0,j);x.lineTo(w,j);x.stroke()}
 const W=w/s,pen=H.t%W*s,at=RM?t=>(t%W+W)%W*s:t=>w-(H.t-t)*s;if(mark)marks(w,h,W,at);
 x.strokeStyle='#17202e';x.lineWidth=2;x.lineJoin='round';x.beginPath();const a=Math.min(h*.6,mm*14);let up=true;for(let i=0;i<=w;i+=.75){const back=RM?(pen-i+w)%w:w-i;if(RM&&back>w-14){up=true;continue}const y=h*.72-volt(H.t-back/s)*a;up?x.moveTo(i,y):x.lineTo(i,y);up=false}x.stroke()}
// تعليم موجة واحدة على التخطيط (الحقل الاختياري mark): شريط خلفها، واسمها تحت آخر واحدة اكتملت.
const MARKS={p:'P wave',pr:'PR interval',qrs:'QRS',st:'ST segment',t:'T wave',rr:''};
function spans(){const n=H.q.filter(q=>!q.w),P=q=>H.p.filter(p=>p<q.t&&q.t-p<.6).pop();
 if(mark==='p')return H.p.map(p=>[p-.01,p+.11]);
 if(mark==='pr')return n.filter(P).map(q=>[P(q)-.01,q.t-.005]);
 if(mark==='rr')return H.q.slice(-2).length<2?[]:[H.q.slice(-2).map(q=>q.t+.036)];
 const[a,b]={qrs:[-.01,.09],st:[.09,.2],t:[.2,.4]}[mark];return n.map(q=>[q.t+a,q.t+b])}
function marks(w,h,W,at){const v=spans().filter(([a,b])=>b<=H.t&&H.t-a<W-.2&&at(b)>at(a));if(!v.length)return;
 x.fillStyle='rgba(13,110,100,.2)';x.strokeStyle=x.fillStyle;const rr=mark==='rr';if(!rr)v.forEach(([a,b])=>x.fillRect(at(a),0,at(b)-at(a),h));
 const[a,b]=v[v.length-1],l=at(a),e=at(b),y=h-17;if(rr){x.strokeStyle='#0b5d55';x.lineWidth=2;x.beginPath();x.moveTo(l,y-5);x.lineTo(l,y+5);x.moveTo(l,y);x.lineTo(e,y);x.moveTo(e,y-5);x.lineTo(e,y+5);x.stroke()}
 const n=Math.round((b-a)*50)/10,s=rr?n+' large boxes':MARKS[mark];x.font='700 12px Roboto,"Segoe UI",Arial,sans-serif';x.textAlign='center';const m=x.measureText(s).width/2+3,c=Math.max(m,Math.min(w-m,(l+e)/2));
 x.fillStyle='#fff8f6';x.fillRect(c-m,h-14,2*m,14);x.fillStyle='#0b5d55';x.fillText(s,c,h-3)}
const mix=(a,b,k)=>'#'+[1,3,5].map(i=>Math.round(parseInt(a.substr(i,2),16)*(1-k)+parseInt(b.substr(i,2),16)*k).toString(16).padStart(2,'0')).join(''),cl=v=>Math.max(0,Math.min(1,v));
const pulse=(d,a,b,c)=>d<a?0:d<b?(d-a)/(b-a):cl(1-(d-b)/(c-b)),line=(id,d,a,b)=>{const e=$(id),k=(d-a)/(b-a);e.style.display=k>0&&k<1.5?'':'none';e.style.strokeDasharray=RM?'none':'.45 2';e.style.strokeDashoffset=RM?'0':String(.45-Math.min(k,1.5)*1)};
function heart(){let A,A2;const p=H.p.length?H.t-H.p[H.p.length-1]:9,L=H.q[H.q.length-1],q=L?H.t-L.t:9,af=H.atria==='af',V=pulse(q,.01,.08,.42),sz=RM?0:4;A=af?RM?.45:.35+.3*Math.sin(H.t*47):pulse(p,0,.07,.28);A2=af?RM?.45:.35+.3*Math.sin(H.t*61+2):pulse(p,.03,.1,.3);
 $('ra').setAttribute('fill',mix('#7e3040','#ff8fa3',A));$('la').setAttribute('fill',mix('#7e3040','#ff8fa3',A2));$('rv').setAttribute('fill',mix('#8f3a2c','#ff8a5c',V));$('lv').setAttribute('fill',mix('#8f3a2c','#ff8a5c',V));
 $('sa').setAttribute('fill',H.sa&&!af?mix('#f0b429','#ffffff',pulse(p,0,.02,.12)):'#5b6472');$('sa').setAttribute('r',12+sz*(af?0:pulse(p,0,.02,.12)));
 const junc=H.link&&!H.sa&&!af,av=junc?pulse(q,-.02,.01,.1):af?pulse(q+.03,0,.03,.12):pulse(p,.05,.1,H.pr+.01);$('av').setAttribute('fill',mix('#f0b429','#ffffff',av));$('av').setAttribute('r',10+sz*av);
 line('s1',af?9:p,0,.05);line('s1b',af?9:p,0,.07);const down=H.link?q+.03:9;line('s2',down,0,.02);const b=H.link?q:9;line('s3',b,0,.06);line('s4',L&&L.w?q:b,L&&L.w?0:0,L&&L.w?.14:.06);$('cutm').style.display=H.link?'none':'';
 $('svg').style.transform=''}
// ---------- الخطوات ----------
let k=Math.max(0,Math.min(D.steps.length-1,+Q.get('step')||0)),speed=1,run=null,find=null,done={},score={},chal=[],showT=false,mark=null;
const B=$('body'),el=(t,c,s)=>{const e=document.createElement(t);if(c)e.className=c;if(s!==undefined)e.textContent=s;return e},btn=(s,f,c)=>{const b=el('button',c,s);b.onclick=f;return b};
const list=a=>{const o=el(a.length>1?'ol':'p');if(a.length>1)a.forEach(s=>o.append(el('li','',s)));else o.textContent=a[0];return o};
const setSpeed=v=>{speed=v;$('slow').textContent=v<1?U.norm:U.slow;$('slow').setAttribute('aria-pressed',v<1)};
$('slow').onclick=()=>setSpeed(speed<1?1:.2);
const allow=v=>{$('next').disabled=!v;$('next').style.visibility=v?'':'hidden';if(v)done[k]=1};
const hideHeart=v=>{$('hide').style.display=v?'flex':'none';$('hide').textContent=U.hidden;$('rate').style.visibility=v?'hidden':''};
function why(s,head,ok){const w=el('div','why');if(head)w.append(el('p','res '+(ok?'ok':'no'),head));w.append(el('p','',s.why));B.append(w);w.scrollIntoView({block:'nearest'})}
function waitFor(beats,text,then){const p=el('p','q',text),w=el('div','waitb'),i=el('i');w.append(i);B.append(p,w);run={from:H.count,beats,i,then};w.scrollIntoView({block:'nearest'})}
function show(){const s=D.steps[k];B.innerHTML='';B.scrollTop=0;run=null;showT=false;find=null;mark=s.mark in MARKS?s.mark:null;cv.setAttribute('aria-label','ECG trace'+(mark?', '+(MARKS[mark]||'distance between two QRS peaks')+' marked':''));hideHeart(false);setSpeed(s.slow?.2:1);
 $('ttl').textContent=D.title;$('pb').style.width=(k+1)/D.steps.length*100+'%';$('pn').textContent=(k+1)+' / '+D.steps.length;$('back').style.visibility=k?'':'hidden';$('back').textContent=U.back;$('next').textContent=k===D.steps.length-1?U.fin:U.next;
 B.append(el('h1','',s.title));if(s.do)B.append(list(s.do));allow(!!done[k]);setup({});warp(s.slow&&!mark?0:7);send('lab.step',{id:s.id,index:k,total:D.steps.length});({watch,find:findStep,predict,challenge,free,summary})[s.type](s)}
function watch(s){waitFor(s.beats,s.wait,()=>{why(s);allow(true)})}
function findStep(s){let n=0;const m=el('p','res','');B.append(m);find=p=>{if(p===s.target){find=null;m.className='res ok';m.textContent='Correct.';why(s);allow(true)}else{n++;m.className='res no';m.textContent='That is the '+({sa:'SA node',av:'AV node',bundle:'AV bundle',atria:'atrial muscle',ventricles:'ventricular muscle'})[p]+'. '+(n>1?s.hint:'Try again.')}}}
function predict(s){B.append(el('p','q',s.q));const o=el('div','opts');let pick=-1;const go=btn(s.action,()=>{go.remove();[...o.children].forEach(b=>b.disabled=true);if(s.set){setup(s.set,true);H.afFrom=H.t}showT=!!s.timer;score[s.id]=pick===s.answer;waitFor(s.beats,s.wait,()=>{showT=false;[...o.children].forEach((b,i)=>{if(i===s.answer)b.classList.add('right');else if(i===pick)b.classList.add('wrong')});why(s,pick===s.answer?'Your prediction was right.':'Now you have seen it: '+s.options[s.answer].toLowerCase()+'.',pick===s.answer);allow(true)})},'go');go.style.display='none';
 s.options.forEach((t,i)=>o.append(btn(t,()=>{pick=i;[...o.children].forEach((b,j)=>b.classList.toggle('pick',j===i));go.style.display='';go.scrollIntoView({block:'nearest'})})));B.append(o,go)}
function warp(sec){for(let i=0;i<sec*50;i++)step(.02)}
function challenge(s){const box=el('div');B.append(box);let r=0;const got=[];const round=()=>{const R=s.rounds[r];box.innerHTML='';setup(R.set);H.afFrom=0;warp(R.skip);hideHeart(true);box.append(el('p','q','ECG '+(r+1)+' of '+s.rounds.length));const o=el('div','opts');s.options.forEach((t,i)=>o.append(btn(t,()=>{[...o.children].forEach((b,j)=>{b.disabled=true;if(j===R.answer)b.classList.add('right');else if(j===i)b.classList.add('wrong')});got.push(i===R.answer);chal=got;hideHeart(false);box.append(el('p','res '+(i===R.answer?'ok':'no'),i===R.answer?'Correct.':'Not this one.'),el('p','',R.why));if(++r<s.rounds.length)box.append(btn(U.nextEcg,round,'go'));else allow(true);box.lastChild.scrollIntoView({block:'nearest'})})));box.append(o)};round()}
const TOOLS=[{label:'Slow the SA node',set:{sa:43}},{label:'Silence the SA node',set:{sa:0}},{label:'Cut the AV bundle',set:{link:false}},{label:'Scramble the atria',set:{atria:'af'}}];
function free(s){const o=el('div','opts');[...(s.tools||TOOLS).map(t=>[t.label,t.set]),[U.rep,{}]].forEach(a=>o.append(btn(a[0],()=>{setup(a[1],true);H.afFrom=H.t;[...o.children].forEach(b=>b.classList.remove('pick'));event.currentTarget.classList.add('pick');showT=a[1].sa===0||a[1].link===false})));B.append(o);allow(true)}
function summary(s){const v=Object.values(score),u=el('ul');s.points.forEach(p=>u.append(el('li','',p)));B.append(u);if(v.length)B.append(el('p','res','Predictions right: '+v.filter(Boolean).length+' of '+v.length+(chal.length?'. ECGs read correctly: '+chal.filter(Boolean).length+' of '+chal.length:'')+'. This is not graded.'));const d=el('div','src');d.append(el('p','src','Simplified simulation for teaching. Not medically reviewed yet. Sources:'));D.sources.forEach(q=>{const p=el('p','src'),a=el('a','',q.title);a.href=q.url;a.target='_blank';a.rel='noopener';p.append(a);d.append(p)});B.append(d);allow(true)}
$('next').onclick=()=>{if(k<D.steps.length-1){k++;show()}else send('lab.completed',{id:D.id,predictions:score,challenge:chal})};$('back').onclick=()=>{if(k){k--;show()}};
document.querySelectorAll('.pt').forEach(e=>{const f=()=>find&&find(e.dataset.p);e.addEventListener('click',f);e.addEventListener('keydown',v=>{if(v.key==='Enter'||v.key===' '){v.preventDefault();f()}})});
addEventListener('message',e=>{const m=e.data;if(m&&m.target==='break-it-lab'&&m.type==='step.open'){k=Math.max(0,Math.min(D.steps.length-1,+m.payload.index||0));show()}});
function bpm(a){if(a.length<2)return 0;const r=a.slice(-6);return Math.round(60*(r.length-1)/(r[r.length-1]-r[0]))}
function hud(){const af=H.atria==='af',v=bpm(H.q.map(q=>q.t).filter(t=>t>H.mark)),since=H.t-H.lastQ,vv=since>2.4?'no beat':v?v+' / min':'...';$('rate').textContent='Atria: '+(af?'quivering':H.sa?H.sa+' / min':'no signal')+'   |   Ventricles: '+vv;$('timer').textContent=showT&&since>1.3?'No ventricular beat for '+since.toFixed(1)+' s':''}
let last=0,ht=0;function tick(t){const dt=Math.min(.05,(t-last)/1000||0);last=t;if(!document.hidden){step(dt*speed);heart();ecg();if(t-ht>120){hud();ht=t}
 if(run){const n=H.count-run.from;run.i.style.width=Math.min(1,n/run.beats)*100+'%';if(n>=run.beats&&H.t-H.lastQ>.35){const f=run.then;run=null;f()}}}requestAnimationFrame(tick)}
for(let i=0;i<k;i++)done[i]=1;H.afFrom=0;show();requestAnimationFrame(tick);send('lab.ready',{id:D.id,version:D.version});window.__lab={H,go:i=>{k=i;show()},warp};
})();
