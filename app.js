const KEY='aace_portal_v1';
let db=JSON.parse(localStorage.getItem(KEY)||'null')||structuredClone(window.SEED);
let session=JSON.parse(sessionStorage.getItem('aace_session')||'null');
const save=()=>localStorage.setItem(KEY,JSON.stringify(db));
const $=s=>document.querySelector(s); const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
async function hash(t){const b=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(t));return [...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('')}
$('#mode').textContent='বর্তমানে এই browser-এ data সংরক্ষিত হচ্ছে (local mode)। Supabase backend বসালে সব device-এ একই data দেখাবে।';
function nav(){$('#nav').innerHTML=session?`<button class="secondary" onclick="home()">Dashboard</button><button onclick="logout()">Logout (${esc(session.name)})</button>`:`<button class="secondary" onclick="loginView()">Login</button><button onclick="registerView()">Register</button><button class="secondary" onclick="adminView()">Admin</button>`}
function logout(){session=null;sessionStorage.removeItem('aace_session');nav();landing()}
function landing(){nav();$('#app').innerHTML=`<section class="card"><h2>শিক্ষার্থী Portal</h2>
<p>AI Automation &amp; Earning Centre-এর শিক্ষার্থীদের জন্য — Announcement, Attendance, Homework ও Classwork এক জায়গায়। সবকিছু count হবে।</p>
<div class="grid"><div class="card"><div class="stat">62</div>Team 6 শিক্ষার্থী (ID 601–662)</div>
<div class="card"><div class="stat">6</div>Team অনুযায়ী আলাদা হিসাব</div>
<div class="card"><div class="stat">100%</div>Attendance, HW ও Classwork count</div></div>
<p><button onclick="registerView()">নিজের account বানান</button> <button class="secondary" onclick="loginView()">Login করুন</button></p>
<div class="warn">Register-এর পর Admin approve করলেই login চালু হবে। Login: Unique ID + Gmail + নিজের বসানো password।</div></section>
${announcements('সবাই')}`}
function announcements(team){const list=db.announcements.filter(a=>a.team==='সবাই'||a.team===team).slice().reverse();
return `<section class="card"><h3>📢 Announcement</h3>${list.length?list.map(a=>`<article><b>${esc(a.title)}</b> <span class="badge">${esc(a.team)}</span> <small>${esc(a.date)}</small><p>${esc(a.body)}</p></article>`).join('<hr>'):'<p>কোনো announcement নেই।</p>'}</section>`}
function registerView(){nav();$('#app').innerHTML=`<section class="card"><h2>Register করুন</h2><form id="f">
<label>নাম</label><input name="name" required>
<label>Unique ID</label><input name="id" required placeholder="যেমন 601">
<label>Gmail</label><input name="gmail" type="email" required>
<label>WhatsApp নম্বর</label><input name="whatsapp" required>
<label>Team</label><select name="team">${db.teams.map(t=>`<option ${t==='Team 6'?'selected':''}>${t}</option>`).join('')}</select>
<label>ঠিকানা / বিস্তারিত তথ্য</label><textarea name="details"></textarea>
<label>Password বসান</label><input name="password" type="password" required minlength="6">
<button>Register জমা দিন</button></form><p id="msg"></p></section>`;
$('#f').onsubmit=async e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));d.id=d.id.trim();
if(db.accounts.some(a=>a.id===d.id)){$('#msg').innerHTML='<span class="warn">এই ID দিয়ে account আগেই আছে।</span>';return}
const r=db.roster.find(x=>String(x.id)===d.id);
const match=r&&r.gmail&&r.gmail.toLowerCase()===d.gmail.toLowerCase();
db.accounts.push({...d,password:await hash(d.password),status:'pending',rosterMatch:!!match,date:new Date().toISOString().slice(0,10)});save();
$('#app').innerHTML=`<section class="card ok"><h2>ধন্যবাদ, ${esc(d.name)}</h2><p>আপনার registration জমা হয়েছে। Admin approve করলে Unique ID + Gmail + password দিয়ে login করতে পারবেন।</p>${r?(match?'<p>✓ ID ও Gmail আমাদের তালিকার সাথে মিলেছে।</p>':'<p>⚠ ID/Gmail তালিকার সাথে পুরো মেলেনি — Admin যাচাই করবেন।</p>'):'<p>⚠ এই ID তালিকায় নেই — Admin যাচাই করবেন।</p>'}</section>`}}
function loginView(){$('#app').innerHTML=`<section class="card"><h2>শিক্ষার্থী Login</h2><form id="f">
<label>Unique ID</label><input name="id" required><label>Gmail</label><input name="gmail" type="email" required>
<label>Password</label><input name="password" type="password" required><button>Login</button></form><p id="msg"></p></section>`;
$('#f').onsubmit=async e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
const ph=await hash(d.password);const a=db.accounts.find(x=>x.id===d.id.trim()&&x.gmail.toLowerCase()===d.gmail.toLowerCase()&&x.password===ph);
if(!a){$('#msg').textContent='ID, Gmail বা password মেলেনি।';return}
if(a.status!=='approved'){$('#msg').textContent=a.status==='pending'?'আপনার account Admin-এর approval-এর অপেক্ষায় আছে।':'আপনার account approve হয়নি। Admin-এর সাথে যোগাযোগ করুন।';return}
session={role:'student',id:a.id,name:a.name,team:a.team};sessionStorage.setItem('aace_session',JSON.stringify(session));home()}}
function counts(id,team){let hw={y:0,n:0,t:0},cw={y:0,n:0,t:0};
db.assignments.filter(a=>a.team===team).forEach(a=>{const c=a.type==='HW'?hw:cw;c.t++;const s=a.submissions[id];if(s?.status==='Yes')c.y++;if(s?.status==='No')c.n++});
let present=0,total=0;Object.values(db.attendance).forEach(day=>{if(id in day){total++;if(day[id])present++}});
return{hw,cw,present,total,pct:total?Math.round(present/total*100):0}}
function home(){if(!session)return landing();nav();session.role==='admin'?adminHome():studentHome()}
function studentHome(){const c=counts(session.id,session.team);
$('#app').innerHTML=`<section class="card"><h2>আসসালামু আলাইকুম, ${esc(session.name)}</h2><span class="badge">${esc(session.team)}</span> <span class="badge">ID ${esc(session.id)}</span>
<div class="grid"><div class="card"><div class="stat">${c.pct}%</div>Attendance (${c.present}/${c.total} দিন Present)</div>
<div class="card"><div class="stat">${c.hw.y}/${c.hw.t}</div>HW Yes (No ${c.hw.n})</div>
<div class="card"><div class="stat">${c.cw.y}/${c.cw.t}</div>Classwork Yes (No ${c.cw.n})</div></div></section>
${announcements(session.team)}
<section class="card"><h3>আমার Attendance</h3>${Object.keys(db.attendance).length?`<table><tr><th>তারিখ</th><th>অবস্থা</th></tr>${Object.entries(db.attendance).sort().reverse().filter(([,d])=>session.id in d).map(([date,d])=>`<tr><td>${date}</td><td>${d[session.id]?'✅ Present':'❌ Absent'}</td></tr>`).join('')}</table>`:'<p>এখনো attendance দেওয়া হয়নি। Attendance Admin/Trainer দেবেন।</p>'}</section>
<section class="card"><h3>HW ও Classwork জমা দিন</h3>${db.assignments.filter(a=>a.team===session.team).map(a=>{const s=a.submissions[session.id];
return `<article class="card"><b>${esc(a.type)}: ${esc(a.title)}</b> ${a.deadline?`<span class="badge">শেষ সময় ${esc(a.deadline)}</span>`:''}
${a.note?`<p><small>${esc(a.note)}</small></p>`:''}${s?`<p class="ok">জমা হয়েছে: <b>${esc(s.status)}</b>${s.reason?' — '+esc(s.reason):''}${s.proof?' — <a href="'+esc(s.proof)+'" target="_blank">Proof</a>':''}</p>`:''}
<form onsubmit="submitWork(event,${a.id})"><select name="status"><option>Yes</option><option>No</option></select>
<input name="proof" placeholder="Proof link (Yes হলে, ঐচ্ছিক)"><input name="reason" placeholder="কারণ (No হলে আবশ্যক)"><button>জমা দিন</button></form></article>`}).join('')}</section>`}
function submitWork(e,aid){e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
if(d.status==='No'&&!d.reason.trim()){alert('No দিলে কারণ লিখতেই হবে।');return}
const a=db.assignments.find(x=>x.id===aid);a.submissions[session.id]={status:d.status,reason:d.reason,proof:d.proof,date:new Date().toISOString().slice(0,10)};save();studentHome()}
function adminView(){$('#app').innerHTML=`<section class="card"><h2>Admin Login</h2>
${db.adminHash?'':'<div class="warn">প্রথমবার: নিচে নিজের Admin password বসান — এটাই এরপর Admin password হবে। কারো সাথে share করবেন না।</div>'}
<form id="f"><label>Admin password</label><input name="password" type="password" required><button>${db.adminHash?'Login':'Admin password বসিয়ে ঢুকুন'}</button></form><p id="msg"></p></section>`;
$('#f').onsubmit=async e=>{e.preventDefault();const p=new FormData(e.target).get('password');const h=await hash(p);
if(!db.adminHash){db.adminHash=h;save()}
else if(db.adminHash!==h){$('#msg').textContent='ভুল password।';return}
session={role:'admin',name:'Admin'};sessionStorage.setItem('aace_session',JSON.stringify(session));home()}}
function adminHome(){const pending=db.accounts.filter(a=>a.status==='pending');
$('#app').innerHTML=`<section class="card"><h2>Admin Dashboard</h2><div class="grid">
<div class="card"><div class="stat">${pending.length}</div>Approval বাকি</div>
<div class="card"><div class="stat">${db.accounts.filter(a=>a.status==='approved').length}</div>Approved শিক্ষার্থী</div>
<div class="card"><div class="stat">${db.roster.length}</div>Team 6 তালিকা (601–662)</div></div></section>

<section class="card"><h3>⏳ Pending Registration — Approve / Reject</h3>
${pending.length?`<table><tr><th>ID</th><th>নাম</th><th>Gmail</th><th>WhatsApp</th><th>Team</th><th>তালিকা মিল</th><th>কাজ</th></tr>
${pending.map(a=>`<tr><td>${esc(a.id)}</td><td>${esc(a.name)}</td><td>${esc(a.gmail)}</td><td>${esc(a.whatsapp)}</td><td>${esc(a.team)}</td><td>${a.rosterMatch?'✓':'⚠'}</td>
<td><button onclick="decide('${esc(a.id)}','approved')">Approve</button> <button class="danger" onclick="decide('${esc(a.id)}','rejected')">Reject</button></td></tr>`).join('')}</table>`:'<p>কোনো pending নেই।</p>'}</section>

<section class="card"><h3>📢 Announcement দিন</h3><form id="ann">
<label>কাদের কাছে যাবে</label><select name="team"><option>সবাই</option>${db.teams.map(t=>`<option>${t}</option>`).join('')}</select>
<label>শিরোনাম</label><input name="title" required><label>লেখা</label><textarea name="body" required></textarea>
<button>Announcement প্রকাশ করুন</button></form></section>

<section class="card"><h3>✅ Attendance দিন (Admin/Trainer)</h3><form id="att">
<label>তারিখ</label><input name="date" type="date" required value="${new Date().toISOString().slice(0,10)}">
<label>Team</label><select name="team" id="attTeam">${db.teams.map(t=>`<option ${t==='Team 6'?'selected':''}>${t}</option>`).join('')}</select>
<div id="attList"></div><button>Attendance সংরক্ষণ করুন</button></form></section>

<section class="card"><h3>📚 নতুন HW / Classwork দিন</h3><form id="asg">
<label>ধরন</label><select name="type"><option>HW</option><option>Classwork</option></select>
<label>Team</label><select name="team">${db.teams.map(t=>`<option ${t==='Team 6'?'selected':''}>${t}</option>`).join('')}</select>
<label>শিরোনাম</label><input name="title" required><label>শেষ সময়</label><input name="deadline" type="date">
<button>যোগ করুন</button></form></section>

<section class="card"><h3>📊 Report — Team 6 (সব count)</h3><button class="secondary" onclick="exportCsv()">CSV Download</button>
<table><tr><th>ID</th><th>নাম</th><th>Account</th><th>Attendance</th><th>HW Yes/Total</th><th>HW No</th><th>Classwork Yes/Total</th></tr>
${db.roster.map(r=>{const c=counts(String(r.id),r.team);const a=db.accounts.find(x=>x.id===String(r.id));
return `<tr><td>${r.id}</td><td>${esc(r.name)}</td><td>${a?esc(a.status):'register করেনি'}</td><td>${c.pct}% (${c.present}/${c.total})</td><td>${c.hw.y}/${c.hw.t}</td><td>${c.hw.n}</td><td>${c.cw.y}/${c.cw.t}</td></tr>`}).join('')}</table></section>

<section class="card"><h3>📝 HW/Classwork জমার বিস্তারিত</h3>
${db.assignments.map(a=>{const s=Object.entries(a.submissions);return `<article><b>${esc(a.team)} — ${esc(a.type)}: ${esc(a.title)}</b>
<p>Yes ${s.filter(([,v])=>v.status==='Yes').length} • No ${s.filter(([,v])=>v.status==='No').length} • জমা দেয়নি ${db.roster.filter(r=>r.team===a.team).length-s.length}</p>
${s.length?`<table><tr><th>ID</th><th>অবস্থা</th><th>কারণ / Proof</th></tr>${s.map(([id,v])=>`<tr><td>${esc(id)}</td><td>${esc(v.status)}</td><td>${esc(v.reason)} ${v.proof?'<a href="'+esc(v.proof)+'" target="_blank">Proof</a>':''}</td></tr>`).join('')}</table>`:''}</article>`}).join('<hr>')}</section>`;
const renderAtt=()=>{const team=$('#attTeam').value;const people=team==='Team 6'?db.roster:db.accounts.filter(a=>a.team===team&&a.status==='approved').map(a=>({id:a.id,name:a.name}));
$('#attList').innerHTML=people.length?people.map(p=>`<label style="display:block;padding:6px 0"><input type="checkbox" name="present" value="${p.id}" style="width:auto"> ${p.id} — ${esc(p.name)} (Present)</label>`).join(''):'<p>এই team-এ কেউ নেই।</p>'};
$('#attTeam').onchange=renderAtt;renderAtt();
$('#ann').onsubmit=e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
db.announcements.push({id:Date.now(),...d,date:new Date().toISOString().slice(0,10)});save();alert('Announcement প্রকাশ হয়েছে।');adminHome()};
$('#att').onsubmit=e=>{e.preventDefault();const f=new FormData(e.target);const date=f.get('date'),team=f.get('team');
const present=new Set(f.getAll('present'));const people=team==='Team 6'?db.roster:db.accounts.filter(a=>a.team===team&&a.status==='approved');
db.attendance[date]=db.attendance[date]||{};people.forEach(p=>db.attendance[date][String(p.id)]=present.has(String(p.id)));save();alert('Attendance সংরক্ষণ হয়েছে।');adminHome()};
$('#asg').onsubmit=e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
db.assignments.push({id:Date.now(),...d,note:'',submissions:{}});save();alert('যোগ হয়েছে।');adminHome()}}
function decide(id,status){const a=db.accounts.find(x=>x.id===id);if(a)a.status=status;save();adminHome()}
function exportCsv(){const rows=[['ID','Name','Gmail','Team','Account','Attendance %','Present','Total days','HW Yes','HW No','HW Total','Classwork Yes','Classwork Total']];
db.roster.forEach(r=>{const c=counts(String(r.id),r.team);const a=db.accounts.find(x=>x.id===String(r.id));
rows.push([r.id,r.name,r.gmail,r.team,a?a.status:'not registered',c.pct,c.present,c.total,c.hw.y,c.hw.n,c.hw.t,c.cw.y,c.cw.t])});
const blob=new Blob([rows.map(r=>r.map(x=>'"'+String(x).replaceAll('"','""')+'"').join(',')).join('\n')],{type:'text/csv'});
const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download='team6-report.csv';a.click()}
landing();
