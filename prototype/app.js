import {parse} from './parser.mjs';
import {mountCalendars} from './calendar-ui.js';
const calendarView=mountCalendars(()=>plans, id=>{const p=plans.find(p=>p.id===id);if(p)edit(p);});
const $ = s => document.querySelector(s);
const key = 'ourcalendar-personal-prototype-v1';
let plans = [], selected = null, filter = 'all', pending = null;
try { const stored = JSON.parse(localStorage.getItem(key) || '[]'); if (!Array.isArray(stored)) throw Error(); plans = stored.filter(p => p && typeof p.id === 'string' && typeof p.title === 'string' && ['tentative','confirmed'].includes(p.status)); }
catch { $('#error').textContent = '保存データを読み込めませんでした。ブラウザの保存設定を確認してください。'; }
function node(tag, text, className) { const el = document.createElement(tag); el.textContent = text; if (className) el.className = className; return el; }
function button(text, fn) { const el = node('button', text); el.type='button'; el.onclick=fn; return el; }
function say(text, user=false) { const el=node('div','',`message${user?' user':''}`); el.append(node('small',user?'あなた':'OurCalendar'),node('div',text)); $('#messages').append(el); el.scrollIntoView({block:'nearest',behavior:'smooth'}); }
function save(next) { try {localStorage.setItem(key,JSON.stringify(next)); plans=next; $('#error').textContent=''; render(); return true;} catch {$('#error').textContent='保存できませんでした。空き容量やブラウザの保存設定を確認し、もう一度試してください。';return false;} }
function render() {
  calendarView.render();
  $('#plans').replaceChildren();
  const visible=plans.filter(p=>filter==='all'||p.status===filter);
  if(!visible.length) $('#plans').append(node('div',filter==='all'?'まだ予定はありません。\n会話から最初の予定を残してみましょう。':'この状態の予定はありません。','empty'));
  for(const p of visible){
    const card=node('article','',`plan${selected===p.id?' selected':''}`);
    card.append(node('span',p.status==='confirmed'?'確定':'未確定',`badge ${p.status}`),node('h3',p.title),node('p',`${p.day || '日付未定'}　${p.time || '時刻未定'}`));
    if(p.notes) card.append(node('p',p.notes));
    const actions=node('div','','actions');
    actions.append(button('会話で続きを決める',()=>{selected=p.id;pending=null;render();say(`「${p.title}」の続きですね。日時を教えてください。例：明日15時。詳しく編集することもできます。`);$('#input').focus();}),button('編集',()=>edit(p)),button('削除',()=>{
      if(confirm(`「${p.title}」を削除しますか？`)) {if(save(plans.filter(x=>x.id!==p.id)) && selected===p.id){selected=null;render();}}
    })); card.append(actions);$('#plans').append(card);
  }
  const p=plans.find(p=>p.id===selected); $('#context').hidden=!p;
  $('#context').replaceChildren();if(p) $('#context').append(node('span',`会話中：${p.title}　`),button('終了',()=>{selected=null;pending=null;render();}));
}
function edit(p) {
 const dialog=document.createElement('dialog'); const form=document.createElement('form');
 form.append(node('h2',p.status==='confirmed'?'予定を編集':'予定を確かめる'));
 const fields={};for(const [name,label,type,value] of [['title','予定の名前','text',p.title],['day','日付（未定なら空欄）','date',p.day||''],['time','時刻（未定なら空欄）','time',p.time||'']]){
  const l=node('label',label);const i=document.createElement('input');i.type=type;i.value=value;i.required=name==='title';i.maxLength=name==='title'?200:524288;l.append(i);form.append(l);fields[name]=i;
 }
 const hint=node('p','日時がそろうと確定できます。未確定のまま残すこともできます。');form.append(hint);
 const actions=node('div','','actions');
 const commit=status=>{
  if(!form.reportValidity())return;
  const title=fields.title.value.trim();if(!title){fields.title.setCustomValidity('予定の名前を入力してください');fields.title.reportValidity();return;}
  fields.title.setCustomValidity('');
  if(status==='confirmed'&&(!fields.day.value||!fields.time.value)){hint.textContent='確定するには日付と時刻を入力してください。';return;}
  const updated={...p,title,day:fields.day.value||null,time:fields.time.value||null,status};
  if(save(plans.some(x=>x.id===p.id)?plans.map(x=>x.id===p.id?updated:x):[updated,...plans])){dialog.close();say(`「${title}」を${status==='confirmed'?'確定しました':'未確定で残しました'}。`);pending=null;}
 };
 fields.title.oninput=()=>fields.title.setCustomValidity('');
 actions.append(button('未確定で保存',()=>commit('tentative')),button('確定して保存',()=>commit('confirmed')),button('キャンセル',()=>dialog.close()));form.append(actions);form.onsubmit=e=>e.preventDefault();dialog.append(form);document.body.append(dialog);dialog.onclose=()=>dialog.remove();dialog.showModal();
}
$('#chat').onsubmit=e=>{
 e.preventDefault();const text=$('#input').value.trim();if(!text)return;$('#input').value='';say(text,true);
 const data=parse(text);const existing=plans.find(p=>p.id===selected);
 const draft=existing?{...existing,day:data.day||existing.day,time:data.time||existing.time,notes:[existing.notes,text].filter(Boolean).join('\n'),status:'tentative'}:{id:crypto.randomUUID(),title:data.title,day:data.day,time:data.time,notes:text,status:'tentative'};
 pending=draft;
 say(data.uncertain?'まだ決まっていない予定として残せます。内容を確認してください。':draft.day&&draft.time?'日時の候補を読み取りました。内容を確認してから保存してください。':'未定の部分は空欄のまま残せます。日付や時刻は後から決められます。');
 edit(pending);
};
for(const el of document.querySelectorAll('[data-example]'))el.onclick=()=>{$('#input').value=el.dataset.example;$('#input').focus();};
for(const el of document.querySelectorAll('[data-filter]'))el.onclick=()=>{filter=el.dataset.filter;for(const b of document.querySelectorAll('[data-filter]'))b.setAttribute('aria-pressed',String(b===el));render();};
$('#new').onclick=()=>{selected=null;pending=null;render();$('#input').focus();say('新しい予定を教えてください。日時が決まっていなくても大丈夫です。');};
render();
