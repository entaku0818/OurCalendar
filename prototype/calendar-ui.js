import {GOOGLE_CLIENT_ID} from './config.js';
import {googleGet, normalizeGoogle, importICS, eventsOnDay} from './calendars.mjs';
import {localDate} from './parser.mjs';
export function mountCalendars(getPlans, editPlan) {
  const $=s=>document.querySelector(s), el=(t,text)=>{const e=document.createElement(t);e.textContent=text;return e;};
  let month=new Date(new Date().getFullYear(),new Date().getMonth(),1),selected=localDate(new Date()),token=null,expires=0,googleEvents=[],googleCalendars=[],imports=new Map(),hidden=new Set(),epoch=0,loading=false;
  $('#google-client-id').value=GOOGLE_CLIENT_ID;
  function status(text){$('#calendar-status').textContent=text;}
  function range(){return [new Date(month.getFullYear(),month.getMonth(),-6),new Date(month.getFullYear(),month.getMonth()+1,8)];}
  function allEvents(){
    let events=[...googleEvents];const [start,end]=range();
    for(const [source,text]of imports)try{events.push(...importICS(text,source,start,end));}catch(error){status(error.message);}
    for(const p of getPlans())if(p.day){const start=p.time?`${p.day}T${p.time}:00`:p.day;const end=new Date(p.time?start:`${p.day}T00:00:00`);if(p.time)end.setHours(end.getHours()+1);else end.setDate(end.getDate()+1);events.push({id:p.id,title:p.title,start,end:p.time?end.toISOString():localDate(end),allDay:!p.time,source:'このアプリ',calendar:'このアプリ',calendarId:'local',status:p.status});}
    return events.filter(e=>!hidden.has(e.calendarId));
  }
  function sources(){
    const root=$('#calendar-sources');root.replaceChildren();
    const list=[{id:'local',summary:'このアプリ'},...googleCalendars.map(c=>({id:c.id,summary:`Google · ${c.summary}`})),...[...imports.keys()].map(s=>({id:`ics:${s}`,summary:`${s} · 取り込み`}))];
    for(const c of list){const label=el('label',''),input=document.createElement('input');input.type='checkbox';input.checked=!hidden.has(c.id);input.onchange=()=>{input.checked?hidden.delete(c.id):hidden.add(c.id);render();};label.append(input,document.createTextNode(` ${c.summary}`));root.append(label);}
  }
  function render(){
    const events=allEvents();$('#month-label').textContent=month.toLocaleDateString('ja-JP',{year:'numeric',month:'long'});const grid=$('#month-grid');grid.replaceChildren();
    for(const d of ['日','月','火','水','木','金','土']){const e=el('div',d);e.className='weekday';grid.append(e);}
    const first=new Date(month);first.setDate(1-first.getDay());
    for(let i=0;i<42;i++){const date=new Date(first);date.setDate(first.getDate()+i);const day=localDate(date),items=eventsOnDay(events,day),b=el('button',String(date.getDate()));b.type='button';b.setAttribute('aria-label',`${day}、予定${items.length}件`);b.setAttribute('aria-pressed',String(day===selected));if(date.getMonth()!==month.getMonth())b.className='other';if(items.length){const count=el('span',`${items.length}件`);count.className='event-count';b.append(count);}b.onclick=()=>{selected=day;render();};grid.append(b);}
    $('#day-label').textContent=`${new Date(`${selected}T00:00:00`).toLocaleDateString('ja-JP',{month:'long',day:'numeric',weekday:'short'})}の予定`;
    const dayEvents=$('#day-events');dayEvents.replaceChildren();const items=eventsOnDay(events,selected);
    if(!items.length){const empty=el('p',loading?'予定を読み込んでいます…':'表示する予定はありません。');empty.className='empty';dayEvents.append(empty);}
    for(const e of items){const row=el('div','');row.className='calendar-event';row.append(el('span',e.allDay?(e.source==='このアプリ'?'時刻未定':'終日'):new Date(e.start).toLocaleTimeString('ja-JP',{hour:'2-digit',minute:'2-digit'})));const info=el('div','');info.className='event-info';info.append(el('h3',e.title),el('p',`${e.source} · ${e.calendar}${e.status==='tentative'?' · 未確定':''}`));row.append(info);if(e.source==='このアプリ'){const b=el('button','詳細・編集');b.onclick=()=>editPlan(e.id);row.append(b);}dayEvents.append(row);}
  }
  async function refresh(){
    if(!token)return;const current=++epoch;
    if(Date.now()>=expires){googleEvents=[];render();status('Googleの接続期限が切れました。再接続してください。');return;}
    loading=true;status('Googleの予定を取得しています…');
    try{
      const calendars=await googleGet('users/me/calendarList',token,{minAccessRole:'reader'});
      const [start,end]=range();const groups=await Promise.all(calendars.map(async c=>(await googleGet(`calendars/${encodeURIComponent(c.id)}/events`,token,{timeMin:start.toISOString(),timeMax:end.toISOString(),singleEvents:'true',orderBy:'startTime',maxResults:'2500'})).filter(e=>e.status!=='cancelled'&&e.start&&e.end).map(e=>normalizeGoogle(e,c))));
      if(current!==epoch)return;googleCalendars=calendars;googleEvents=groups.flat();status(`Googleの予定を更新しました。${new Date().toLocaleTimeString('ja-JP')} · 表示中の月と前後1週間`);sources();
    }catch(error){if(current!==epoch)return;googleEvents=[];status(error.message);}finally{if(current===epoch){loading=false;render();}}
  }
  $('#google-connect').onclick=()=>{
    const clientId=$('#google-client-id').value.trim();if(!clientId.endsWith('.apps.googleusercontent.com')){status('GoogleのWebクライアントIDを設定してください。');return;}
    if(!window.google?.accounts?.oauth2){status('Googleのログイン機能を読み込めませんでした。ネットワーク接続を確認して再読み込みしてください。');return;}
    const client=window.google.accounts.oauth2.initTokenClient({client_id:clientId,scope:'https://www.googleapis.com/auth/calendar.readonly',include_granted_scopes:false,error_callback:()=>status('Google接続を完了できませんでした。もう一度接続してください。'),callback:response=>{
      if(response.error||!window.google.accounts.oauth2.hasGrantedAllScopes(response,'https://www.googleapis.com/auth/calendar.readonly')){status('カレンダーの読み取りが許可されませんでした。');return;}
      token=response.access_token;expires=Date.now()+Number(response.expires_in)*1000;$('#google-refresh').hidden=false;$('#google-disconnect').hidden=false;refresh();
    }});client.requestAccessToken({prompt:'select_account'});
  };
  $('#google-refresh').onclick=refresh;
  $('#google-disconnect').onclick=()=>{if(token)window.google?.accounts.oauth2.revoke(token,()=>{});token=null;expires=0;++epoch;loading=false;googleEvents=[];googleCalendars=[];$('#google-refresh').hidden=true;$('#google-disconnect').hidden=true;status('Googleの接続を解除しました。');sources();render();};
  $('#ics-file').onchange=async e=>{const file=e.target.files[0];if(!file)return;if(file.size>5*1024*1024){status('5MB以下の.icsファイルを選んでください。');e.target.value='';return;}try{const source=$('#ics-source').value,text=await file.text(),[start,end]=range();const events=importICS(text,source,start,end);imports.set(source,text);$('#ics-clear').hidden=false;status(`${source}のファイルを取り込みました。現在の表示期間に${events.length}件。自動同期はしません。`);sources();render();}catch(error){status(`取り込めませんでした：${error.message}`);}e.target.value='';};
  $('#ics-clear').onclick=()=>{imports.clear();$('#ics-clear').hidden=true;status('取り込んだ予定を表示から外しました。');sources();render();};
  for(const [id,delta]of [['#previous-month',-1],['#next-month',1]])$(id).onclick=()=>{month=new Date(month.getFullYear(),month.getMonth()+delta,1);selected=localDate(month);googleEvents=[];render();refresh();};
  sources();return {render};
}
