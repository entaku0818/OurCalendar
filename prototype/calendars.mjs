import ICAL from './vendor/ical.mjs';
export async function googleGet(path, token, params = {}, fetcher = fetch) {
  const all=[];let pageToken;
  do {
    const query=new URLSearchParams({...params,...(pageToken?{pageToken}:{})});
    const response=await fetcher(`https://www.googleapis.com/calendar/v3/${path}?${query}`,{headers:{Authorization:`Bearer ${token}`}});
    if(!response.ok)throw new Error(response.status===401?'Googleの接続期限が切れました。再接続してください。':`Googleの予定を取得できませんでした（${response.status}）。`);
    const data=await response.json();all.push(...(data.items||[]));pageToken=data.nextPageToken;
  }while(pageToken);
  return all;
}
export function normalizeGoogle(event, calendar) {
  return {id:`google:${calendar.id}:${event.id}`,title:event.summary||'（タイトルなし）',start:event.start.dateTime||event.start.date,end:event.end.dateTime||event.end.date,allDay:!!event.start.date,source:'Google',calendar:calendar.summary,calendarId:calendar.id};
}
export function importICS(text, source, rangeStart, rangeEnd) {
  const component=new ICAL.Component(ICAL.parse(text));
  if(component.name!=='vcalendar')throw Error('カレンダーファイル（.ics）を選んでください。');
  const zones=new Map(component.getAllSubcomponents('vtimezone').map(c=>{const zone=new ICAL.Timezone(c);return [zone.tzid,zone];}));
  const components=component.getAllSubcomponents('vevent');
  for(const c of components)for(const prop of c.getAllProperties()){
    const tzid=prop.getParameter('tzid');if(tzid){if(!zones.has(tzid)&&!['UTC','Etc/UTC','GMT'].includes(tzid))throw Error(`このファイルにはタイムゾーン定義（${tzid}）がありません。Google連携を使うか、タイムゾーン定義付きで書き出してください。`);
      const values=prop.getValues();for(const value of values)if(value instanceof ICAL.Time)value.zone=zones.get(tzid)||ICAL.Timezone.utcTimezone;
    }
  }
  const events=components.map(c=>new ICAL.Event(c));const masters=events.filter(e=>!e.isRecurrenceException());
  for(const master of masters)for(const exception of events.filter(e=>e.isRecurrenceException()&&e.uid===master.uid))master.relateException(exception);
  const output=[];let steps=0;
  function add(event,start,end,title){
    const s=start.toJSDate(),e=end.toJSDate();if(e<=rangeStart||s>=rangeEnd)return;
    output.push({id:`ics:${source}:${event.uid}:${start.toString()}`,title:title||'（タイトルなし）',start:start.isDate?start.toString():s.toISOString(),end:end.isDate?end.toString():e.toISOString(),allDay:start.isDate,source,calendar:component.getFirstPropertyValue('x-wr-calname')||source,calendarId:`ics:${source}`});
  }
  for(const event of masters){
    if(event.component.getFirstPropertyValue('status')==='CANCELLED')continue;
    if(!event.startDate)throw Error('開始日時のない予定が含まれています。');
    if(event.isRecurring()){
      const iterator=event.iterator();let occurrence;
      while((occurrence=iterator.next())){
        if(++steps>50000)throw Error('繰り返し予定が多すぎます。期間を絞って書き出してください。');
        // Include moved exceptions independently below; range guard stops expansion.
        if(occurrence.toJSDate()>=rangeEnd)break;
        const details=event.getOccurrenceDetails(occurrence);
        if(details.item.isRecurrenceException())continue;
        add(event,details.startDate,details.endDate,details.item.summary);
      }
      for(const ex of events.filter(e=>e.isRecurrenceException()&&e.uid===event.uid))if(ex.component.getFirstPropertyValue('status')!=='CANCELLED')add(ex,ex.startDate,ex.endDate,ex.summary);
    } else add(event,event.startDate,event.endDate,event.summary);
  }
  return output;
}
export function eventsOnDay(events, day) {
  const start=new Date(`${day}T00:00:00`),end=new Date(start);end.setDate(end.getDate()+1);
  const date=(value,allDay)=>new Date(allDay?`${value.slice(0,10)}T00:00:00`:value);
  return events.filter(e=>date(e.start,e.allDay)<end&&date(e.end,e.allDay)>start).sort((a,b)=>Number(b.allDay)-Number(a.allDay)||a.start.localeCompare(b.start));
}
