// Conservative local parser: ambiguous input remains tentative for user review.
export function parse(text, now = new Date()) {
  const value = text.normalize('NFKC');
  let day = null, time = null;
  const relative = value.match(/(今日|明日|明後日)/);
  const explicit = value.match(/(?:(\d{4})年)?(\d{1,2})月(\d{1,2})日/);
  if (relative) {
    const d = new Date(now); d.setDate(d.getDate() + ({今日:0,明日:1,明後日:2}[relative[1]]));
    day = localDate(d);
  } else if (explicit) {
    let year = Number(explicit[1] || now.getFullYear());
    const month = Number(explicit[2]), date = Number(explicit[3]);
    let d = new Date(year, month - 1, date);
    if (!explicit[1] && d < new Date(now.getFullYear(), now.getMonth(), now.getDate())) d = new Date(++year, month - 1, date);
    if (d.getFullYear() === year && d.getMonth() === month - 1 && d.getDate() === date) day = localDate(d);
  }
  const clock = value.match(/(午前|午後)?\s*(\d{1,2})(?:時(?:(\d{1,2})分|(半))?|:(\d{2}))/);
  if (clock) {
    let hour = Number(clock[2]); const minute = clock[4] ? 30 : Number(clock[3] || clock[5] || 0);
    if (clock[1] && hour >= 1 && hour <= 12) hour = hour % 12 + (clock[1] === '午後' ? 12 : 0);
    else if (clock[1]) hour = -1;
    if (hour >= 0 && hour < 24 && minute >= 0 && minute < 60) time = `${String(hour).padStart(2,'0')}:${String(minute).padStart(2,'0')}`;
  }
  // Never infer a settled date from tentative, multiple-date, or recurring language.
  const uncertain = /未定|未確定|たぶん|多分|かも|頃|ごろ|くらい|あたり|どちら|または|毎週|毎日|まで|から/.test(value) || (value.match(/今日|明日|明後日|\d{1,2}月\d{1,2}日/g) || []).length > 1;
  let title = value.replace(relative?.[0] || /$^/, '').replace(explicit?.[0] || /$^/, '').replace(clock?.[0] || /$^/, '').replace(/^[\s、,に]+|[\s、,。]+$/g, '').trim();
  return {title: title || value, day, time, uncertain};
}
export function localDate(d) { return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`; }
