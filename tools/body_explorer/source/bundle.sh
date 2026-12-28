set -e
npx esbuild src/main.js --bundle --minify --format=iife --outfile=out/body-explorer.js 2>&1 | tail -2
cp src/page.html out/index.html; sed -i 's/<!--DATA-->//' out/index.html
python3 data.py
python3 - <<'P'
import json,glob,base64
J={k:json.load(open('out/'+k)) for k in('body-index.json','definitions.json','topics.json','cases.json')}
e={f'models/{f.split("/")[-1]}':base64.b64encode(open(f,'rb').read()).decode() for f in glob.glob('out/models/*.glb')}
h=open('src/page.html').read(); js=open('out/body-explorer.js').read().replace('</script','<\\/script')
h=h.replace('<!--DATA-->','<script>window.__JSON='+json.dumps(J,ensure_ascii=False,separators=(',',':')).replace('</','<\\/')+';window.__EMBED='+json.dumps(e)+'</script>').replace('<script src="body-explorer.js"></script>','<script>'+js+'</script>')
open('Body_Explorer_Preview.html','w').write(h)
P
ls -lh Body_Explorer_Preview.html
