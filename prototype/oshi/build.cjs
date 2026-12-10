const fs=require('node:fs');const path=require('node:path');
const header=`<!doctype html><html lang="ja"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="light dark"><title>推しごよみ — OurCalendar</title><style>body{margin:0;padding:20px;background:light-dark(#eeedf5,#100f19);font-family:-apple-system,sans-serif}main{max-width:1100px;margin:auto}@media(max-width:600px){body{padding:0}}</style></head><body><main>
<script>
(()=>{let saved=null;try{saved=JSON.parse(localStorage.getItem('ourcalendar-oshi-v1')||'null');}catch{}window.openai={widgetState:saved,setWidgetState:async value=>{localStorage.setItem('ourcalendar-oshi-v1',JSON.stringify(value));window.openai.widgetState=value;}};})();
</script>
`;
fs.writeFileSync(path.join(__dirname,'index.html'),header+fs.readFileSync(path.join(__dirname,'app-fragment.html'),'utf8')+'\n</main></body></html>\n');
