let session=JSON.parse(sessionStorage.getItem('aace_session')||'null');
let bundle=null, adminData=null;
const $=s=>document.querySelector(s);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
async function hash(t){const b=await crypto.subtle.digest('SHA-256',new TextEncoder().encode('aace:'+t));return [...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('')}
async function rpc(fn,args={}){
  const r=await fetch(window.SUPABASE_URL+'/rest/v1/rpc/'+fn,{method:'POST',headers:{'apikey':window.SUPABASE_ANON_KEY,'Authorization':'Bearer '+window.SUPABASE_ANON_KEY,'Content-Type':'application/json'},body:JSON.stringify(args)});
  const t=await r.text(); let d; try{d=JSON.parse(t)}catch{d={ok:false,msg:t}}
  if(!r.ok) throw new Error(d.message||d.msg||('Server error '+r.status));
  return d;
}
let TEAMS=['Team 1','Team 2','Team 3','Team 4','Team 5','Team 6'];
$('#mode').textContent='সব device-এ একই data — Supabase backend। প্রত্যেক শিক্ষার্থী শুধু নিজের তথ্য দেখতে পাবেন।';
function nav(){$('#nav').innerHTML=session?`<button class="secondary" onclick="home()">Dashboard</button><button onclick="logout()">Logout (${esc(session.name)})</button>`:`<button class="secondary" onclick="loginView()">Login</button><button onclick="registerView()">Register</button><button class="secondary" onclick="adminView()">Admin</button>`}
function logout(){session=null;bundle=null;adminData=null;sessionStorage.removeItem('aace_session');nav();landing()}
function annHtml(list){return `<section class="card notice"><h3>📢 নোটিশ / Announcement</h3>${list&&list.length?list.map(a=>`<article><b>${esc(a.title)}</b> <span class="badge">${esc(a.team)}</span> <small>${esc(String(a.created_at||a.date||'').slice(0,10))}</small><p>${esc(a.body)}</p></article>`).join('<hr>'):'<p>কোনো নোটিশ নেই।</p>'}</section>`}
async function loadTeams(){try{const t=await rpc('public_teams');if(Array.isArray(t)&&t.length)TEAMS=t}catch(e){}}
async function landing(){nav();await loadTeams();let ann=[];
  try{ann=await rpc('public_announcements')}catch(e){}
  $('#app').innerHTML=`<section class="card"><h2>শিক্ষার্থী Portal</h2>
  <p>AI Automation &amp; Earning Centre-এর শিক্ষার্থীদের জন্য — নোটিশ, Attendance, Homework ও Classwork এক জায়গায়। সবকিছু count হবে।</p>
  <div class="grid"><div class="card"><div class="stat">62</div>Team 6 শিক্ষার্থী (ID 601–662)</div>
  <div class="card"><div class="stat">6</div>Team অনুযায়ী আলাদা হিসাব</div>
  <div class="card"><div class="stat">🔒</div>শুধু নিজের তথ্য নিজে দেখবেন</div></div>
  <p><button onclick="registerView()">নিজের account বানান</button> <button class="secondary" onclick="loginView()">Login করুন</button></p>
  <div class="warn">Register-এর পর Admin approve করলেই login চালু হবে। Login: Unique ID + Gmail + নিজের বসানো password।</div></section>${annHtml(ann)}`}
async function registerView(){nav();await loadTeams();$('#app').innerHTML=`<section class="card"><h2>Register করুন</h2><form id="f">
<label>নাম</label><input name="name" required><label>Unique ID</label><input name="id" required placeholder="যেমন 601">
<label>Gmail</label><input name="gmail" type="email" required><label>WhatsApp নম্বর</label><input name="whatsapp" required>
<label>Team</label><select name="team">${TEAMS.map(t=>`<option ${t==='Team 6'?'selected':''}>${t}</option>`).join('')}</select>
<label>ঠিকানা / বিস্তারিত তথ্য</label><textarea name="details"></textarea>
<label>Password বসান</label><input name="password" type="password" required minlength="6">
<button>Register জমা দিন</button></form><p id="msg"></p></section>`;
$('#f').onsubmit=async e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
try{const r=await rpc('register_student',{p_id:d.id.trim(),p_name:d.name,p_gmail:d.gmail,p_whatsapp:d.whatsapp,p_team:d.team,p_details:d.details,p_hash:await hash(d.password)});
if(!r.ok){$('#msg').textContent=r.msg;return}
$('#app').innerHTML=`<section class="card ok"><h2>ধন্যবাদ, ${esc(d.name)}</h2><p>Registration জমা হয়েছে। Admin approve করলে login করতে পারবেন।</p>${r.roster?(r.match?'<p>✓ ID ও Gmail তালিকার সাথে মিলেছে।</p>':'<p>⚠ ID/Gmail তালিকার সাথে পুরো মেলেনি — Admin যাচাই করবেন।</p>'):'<p>⚠ এই ID তালিকায় নেই — Admin যাচাই করবেন।</p>'}</section>`}catch(err){$('#msg').textContent=err.message}}}
function loginView(){nav();$('#app').innerHTML=`<section class="card"><h2>শিক্ষার্থী Login</h2><form id="f">
<label>Unique ID</label><input name="id" required><label>Gmail</label><input name="gmail" type="email" required>
<label>Password</label><input name="password" type="password" required><button>Login</button></form><p id="msg"></p></section>`;
$('#f').onsubmit=async e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
try{const h=await hash(d.password);const r=await rpc('student_bundle',{p_id:d.id.trim(),p_gmail:d.gmail,p_hash:h});
if(!r.ok){$('#msg').textContent=r.msg;return}
bundle=r;session={role:'student',id:r.me.id,name:r.me.name,team:r.me.team,gmail:d.gmail,hash:h};
sessionStorage.setItem('aace_session',JSON.stringify(session));studentHome()}catch(err){$('#msg').textContent=err.message}}}
async function refreshStudent(){bundle=await rpc('student_bundle',{p_id:session.id,p_gmail:session.gmail,p_hash:session.hash});studentHome()}
function myCounts(){let hw={y:0,n:0,t:0},cw={y:0,n:0,t:0};
(bundle.assignments||[]).forEach(a=>{const c=a.type==='HW'?hw:cw;c.t++;if(a.my?.status==='Yes')c.y++;if(a.my?.status==='No')c.n++});
const att=bundle.attendance||[];const present=att.filter(x=>x.present).length;
return{hw,cw,present,total:att.length,pct:att.length?Math.round(present/att.length*100):0}}
function studentHome(){nav();const c=myCounts();
$('#app').innerHTML=`<section class="card"><h2>আসসালামু আলাইকুম, ${esc(session.name)}</h2><span class="badge">${esc(session.team)}</span> <span class="badge">ID ${esc(session.id)}</span>
<div class="grid"><div class="card"><div class="stat">${c.pct}%</div>আমার Attendance (${c.present}/${c.total} দিন Present)</div>
<div class="card"><div class="stat">${c.hw.y}/${c.hw.t}</div>আমার HW Yes (No ${c.hw.n})</div>
<div class="card"><div class="stat">${c.cw.y}/${c.cw.t}</div>আমার Classwork Yes (No ${c.cw.n})</div></div></section>
${annHtml(bundle.announcements)}
<section class="card"><h3>আমার Attendance</h3>${bundle.attendance.length?`<table><tr><th>তারিখ</th><th>অবস্থা</th></tr>${bundle.attendance.map(x=>`<tr><td>${esc(x.date)}</td><td>${x.present?'✅ Present':'❌ Absent'}</td></tr>`).join('')}</table>`:'<p>এখনো attendance দেওয়া হয়নি। Attendance Admin/Trainer দেবেন।</p>'}</section>
<section class="card"><h3>💰 আমার Microstock</h3>
${(()=>{const m=bundle.microstock||[];const tf=m.reduce((a,x)=>a+(x.total_files||0),0);const af=m.reduce((a,x)=>a+(x.approved_files||0),0);const earn=m.reduce((a,x)=>a+Number(x.earning_usd||0),0);
return `<div class="grid"><div class="card"><div class="stat">$${earn.toFixed(2)}</div>আমার মোট Earning</div>
<div class="card"><div class="stat">${tf}</div>আমার মোট File</div>
<div class="card"><div class="stat">${af}</div>Approved File</div></div>
${m.map(x=>{const pct=Math.min(100,Math.round((x.total_files||0)/Math.max(x.target_files||100,1)*100));return `<article class="card"><b>${esc(x.label)}</b> <span class="badge">${esc(x.platform)}</span>
<p>File: ${x.total_files} / Target ${x.target_files||100} • Approved: ${x.approved_files} • Earning: $${Number(x.earning_usd||0).toFixed(2)}</p>
<div style="background:#e5e7eb;border-radius:8px;height:16px"><div style="background:#15803d;height:16px;border-radius:8px;width:${pct}%"></div></div><small>Progress ${pct}%</small></article>`}).join('')}`})()}
<form onsubmit="saveMicro(event)"><h4>Account যোগ / Update করুন</h4>
<label>Label</label><input name="label" required placeholder="Adobe Stock 1">
<label>Platform</label><input name="platform" value="Adobe Stock">
<label>Account নাম</label><input name="account_name"><label>Account Gmail</label><input name="account_email" type="email">
<label>মোট File সংখ্যা</label><input name="total_files" type="number" min="0" value="0">
<label>Approved File</label><input name="approved_files" type="number" min="0" value="0">
<label>Earning (USD $)</label><input name="earning_usd" type="number" step="0.01" min="0" value="0">
<button>সংরক্ষণ করুন</button></form></section>
<section class="card"><h3>আমার HW ও Classwork</h3>${(bundle.assignments||[]).map(a=>`<article class="card"><b>${esc(a.type)}: ${esc(a.title)}</b> ${a.deadline?`<span class="badge">শেষ সময় ${esc(a.deadline)}</span>`:''}
${a.note?`<p><small>${esc(a.note)}</small></p>`:''}${a.my?`<p class="ok">আমার জমা: <b>${esc(a.my.status)}</b>${a.my.reason?' — '+esc(a.my.reason):''}${a.my.proof?' — <a href="'+esc(a.my.proof)+'" target="_blank">Proof</a>':''}</p>`:''}
<form onsubmit="submitWork(event,${a.id})"><select name="status"><option>Yes</option><option>No</option></select>
<input name="proof" placeholder="Proof link (Yes হলে, ঐচ্ছিক)"><input name="reason" placeholder="কারণ (No হলে আবশ্যক)"><button>জমা দিন</button></form></article>`).join('')||'<p>কোনো কাজ নেই।</p>'}</section>`}
async function saveMicro(e){e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
try{const r=await rpc('save_microstock',{p_id:session.id,p_gmail:session.gmail,p_hash:session.hash,p_label:d.label,p_platform:d.platform,p_account_name:d.account_name,p_account_email:d.account_email,p_total:+d.total_files,p_approved:+d.approved_files,p_earning:+d.earning_usd});
if(!r.ok){alert(r.msg);return}await refreshStudent()}catch(err){alert(err.message)}}
async function submitWork(e,aid){e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
if(d.status==='No'&&!d.reason.trim()){alert('No দিলে কারণ লিখতেই হবে।');return}
try{const r=await rpc('submit_work',{p_id:session.id,p_gmail:session.gmail,p_hash:session.hash,p_assignment:aid,p_status:d.status,p_reason:d.reason,p_proof:d.proof});
if(!r.ok){alert(r.msg);return} await refreshStudent()}catch(err){alert(err.message)}}
function adminView(){nav();$('#app').innerHTML=`<section class="card"><h2>Admin Login</h2>
<div class="warn">প্রথমবার নিজের Admin password বসালেই সেটাই Admin password হবে। কারো সাথে share করবেন না।</div>
<form id="f"><label>Admin password</label><input name="password" type="password" required><button>Admin-এ ঢুকুন</button></form><p id="msg"></p></section>`;
$('#f').onsubmit=async e=>{e.preventDefault();const h=await hash(new FormData(e.target).get('password'));
try{const r=await rpc('admin_bundle',{p_hash:h});if(!r.ok){$('#msg').textContent=r.msg;return}
adminData=r;session={role:'admin',name:'Admin',hash:h};sessionStorage.setItem('aace_session',JSON.stringify(session));adminHome()}catch(err){$('#msg').textContent=err.message}}}
async function refreshAdmin(){adminData=await rpc('admin_bundle',{p_hash:session.hash});adminHome()}
async function addStudent(e){e.preventDefault();const d=Object.fromEntries(new FormData(e.target));d.hash=d.password?await hash(d.password):'';delete d.password;await adminAction('add_student',d)}
async function adminMicro(e){e.preventDefault();await adminAction('microstock_edit',Object.fromEntries(new FormData(e.target)))}
async function editStudent(e,id){e.preventDefault();const d=Object.fromEntries(new FormData(e.target));await adminAction('edit',{id,...d})}
async function adminAction(action,payload){const r=await rpc('admin_action',{p_hash:session.hash,p_action:action,p_payload:payload});
if(!r.ok){alert(r.msg);return} await refreshAdmin()}
function countsFor(id,team){let hw={y:0,n:0,t:0},cw={y:0,n:0,t:0};
(adminData.assignments||[]).filter(a=>a.team===team).forEach(a=>{const c=a.type==='HW'?hw:cw;c.t++;const s=(a.submissions||[]).find(x=>String(x.id)===String(id));if(s?.status==='Yes')c.y++;if(s?.status==='No')c.n++});
const att=(adminData.attendance||[]).filter(x=>String(x.id)===String(id));const present=att.filter(x=>x.present).length;
return{hw,cw,present,total:att.length,pct:att.length?Math.round(present/att.length*100):0}}
function adminHome(){nav();if(adminData.teams&&adminData.teams.length)TEAMS=adminData.teams;const pending=adminData.accounts.filter(a=>a.status==='pending');
$('#app').innerHTML=`<section class="card"><h2>Admin Dashboard</h2><div class="grid">
<div class="card"><div class="stat">${pending.length}</div>Approval বাকি</div>
<div class="card"><div class="stat">${adminData.accounts.filter(a=>a.status==='approved').length}</div>Approved শিক্ষার্থী</div>
<div class="card"><div class="stat">${adminData.roster.length}</div>Team 6 তালিকা (601–662)</div></div></section>
<section class="card"><h3>🏫 Team অনুযায়ী</h3><div class="grid">
${TEAMS.map(t=>{const r=adminData.roster.filter(x=>x.team===t);const a=adminData.accounts.filter(x=>x.team===t);const ms=(adminData.microstock||[]).filter(x=>a.some(y=>String(y.id)===String(x.unique_id))||r.some(y=>String(y.id)===String(x.unique_id)));
return `<div class="card"><div class="stat">${r.length}</div><b>${esc(t)}</b><br>তালিকায় ${r.length} জন • Account ${a.length} • Approved ${a.filter(x=>x.status==='approved').length}<br>Microstock earning $${ms.reduce((s,x)=>s+Number(x.earning_usd||0),0).toFixed(2)}</div>`}).join('')}</div>
<form onsubmit="adminAction('add_team',{team:new FormData(event.target).get('team')});event.preventDefault()"><label>নতুন Team যোগ করুন</label><input name="team" required placeholder="Team 7"><button>Team যোগ করুন</button></form></section>
<section class="card"><h3>➕ নতুন শিক্ষার্থী যোগ করুন (Admin)</h3>
<form onsubmit="addStudent(event)"><label>Unique ID</label><input name="id" required placeholder="663">
<label>নাম</label><input name="name" required><label>Gmail</label><input name="gmail" type="email" required>
<label>WhatsApp</label><input name="whatsapp"><label>Team</label><select name="team">${TEAMS.map(t=>`<option ${t==='Team 6'?'selected':''}>${t}</option>`).join('')}</select>
<label>বিস্তারিত</label><textarea name="details"></textarea>
<label>Password (দিলে account-সহ তৈরি হবে, না দিলে শুধু তালিকায় যোগ হবে)</label><input name="password" type="password">
<label>Account অবস্থা</label><select name="status"><option value="approved">Approved (সরাসরি login পারবে)</option><option value="pending">Pending</option></select>
<button>শিক্ষার্থী যোগ করুন</button></form></section>
<section class="card"><h3>⏳ Pending Registration</h3>
${pending.length?`<table><tr><th>ID</th><th>নাম</th><th>Gmail</th><th>WhatsApp</th><th>Team</th><th>তালিকা মিল</th><th>কাজ</th></tr>
${pending.map(a=>`<tr><td>${esc(a.id)}</td><td>${esc(a.name)}</td><td>${esc(a.gmail)}</td><td>${esc(a.whatsapp)}</td><td>${esc(a.team)}</td><td>${a.rosterMatch?'✓':'⚠'}</td>
<td><button onclick="adminAction('decide',{id:'${esc(a.id)}',status:'approved'})">Approve</button> <button class="danger" onclick="adminAction('decide',{id:'${esc(a.id)}',status:'rejected'})">Reject</button></td></tr>`).join('')}</table>`:'<p>কোনো pending নেই।</p>'}</section>
<section class="card"><h3>📢 নোটিশ / Announcement দিন</h3><form id="ann">
<label>কাদের কাছে যাবে</label><select name="team"><option>সবাই</option>${TEAMS.map(t=>`<option>${t}</option>`).join('')}</select>
<label>শিরোনাম</label><input name="title" required><label>লেখা</label><textarea name="body" required></textarea>
<button>নোটিশ প্রকাশ করুন</button></form>${annHtml(adminData.announcements)}</section>
<section class="card"><h3>✅ Attendance দিন (Admin/Trainer)</h3><form id="att">
<label>তারিখ</label><input name="date" type="date" required value="${new Date().toISOString().slice(0,10)}">
<label>Team</label><select name="team" id="attTeam">${TEAMS.map(t=>`<option ${t==='Team 6'?'selected':''}>${t}</option>`).join('')}</select>
<div id="attList"></div><button>Attendance সংরক্ষণ করুন</button></form></section>
<section class="card"><h3>📚 নতুন HW / Classwork দিন</h3><form id="asg">
<label>ধরন</label><select name="type"><option>HW</option><option>Classwork</option></select>
<label>Team</label><select name="team">${TEAMS.map(t=>`<option ${t==='Team 6'?'selected':''}>${t}</option>`).join('')}</select>
<label>শিরোনাম</label><input name="title" required><label>শেষ সময়</label><input name="deadline" type="date">
<button>যোগ করুন</button></form></section>
<section class="card"><h3>👥 সব শিক্ষার্থীর Account — Edit / Suspend / Terminate (শুধু Admin)</h3>
${adminData.accounts.length?adminData.accounts.map(a=>`<article class="card"><b>${esc(a.id)} — ${esc(a.name)}</b> <span class="badge">${esc(a.team)}</span> <span class="badge">${esc(a.status)}</span>
<p><small>${esc(a.gmail)} • ${esc(a.whatsapp)}</small></p>
<form onsubmit="editStudent(event,'${esc(a.id)}')">
<label>নাম</label><input name="name" value="${esc(a.name)}">
<label>Gmail</label><input name="gmail" type="email" value="${esc(a.gmail)}">
<label>WhatsApp</label><input name="whatsapp" value="${esc(a.whatsapp)}">
<label>Team</label><select name="team">${TEAMS.map(t=>`<option ${t===a.team?'selected':''}>${t}</option>`).join('')}</select>
<label>বিস্তারিত তথ্য</label><textarea name="details">${esc(a.details)}</textarea>
<button>তথ্য সংরক্ষণ করুন</button></form>
<p>${a.status==='approved'?`<button class="danger" onclick="if(confirm('সাময়িক access বন্ধ করবেন?'))adminAction('suspend',{id:'${esc(a.id)}'})">সাময়িক বন্ধ (Suspend)</button>`:''}
${a.status==='suspended'?`<button onclick="adminAction('reactivate',{id:'${esc(a.id)}'})">আবার চালু করুন</button>`:''}
${a.status!=='terminated'?`<button class="danger" onclick="if(confirm('স্থায়ীভাবে terminate করবেন? Login আর হবে না।'))adminAction('terminate',{id:'${esc(a.id)}'})">Terminate</button>`:''}</p>
</article>`).join(''):'<p>এখনো কোনো account নেই।</p>'}</section>
<section class="card"><h3>💰 Microstock — সব শিক্ষার্থী (শুধু Admin)</h3>
${(adminData.microstock||[]).length?`<table><tr><th>ID</th><th>Label</th><th>Platform</th><th>File</th><th>Approved</th><th>Earning $</th><th>Target</th><th>Progress</th></tr>
${adminData.microstock.map(x=>`<tr><td>${esc(x.unique_id)}</td><td>${esc(x.label)}</td><td>${esc(x.platform)}</td><td>${x.total_files}</td><td>${x.approved_files}</td><td>${Number(x.earning_usd||0).toFixed(2)}</td><td>${x.target_files||100}</td><td>${Math.min(100,Math.round((x.total_files||0)/Math.max(x.target_files||100,1)*100))}%</td></tr>`).join('')}</table>
<p><b>মোট Earning: $${adminData.microstock.reduce((a,x)=>a+Number(x.earning_usd||0),0).toFixed(2)} • মোট File: ${adminData.microstock.reduce((a,x)=>a+(x.total_files||0),0)}</b></p>`:'<p>এখনো microstock তথ্য নেই।</p>'}
<form onsubmit="adminMicro(event)"><h4>Admin থেকে Edit / Target বসান</h4>
<label>Student ID</label><input name="id" required><label>Label</label><input name="label" required placeholder="Adobe Stock 1">
<label>Platform</label><input name="platform" value="Adobe Stock"><label>Account নাম</label><input name="account_name">
<label>Account Gmail</label><input name="account_email"><label>মোট File</label><input name="total_files" type="number" value="0">
<label>Approved</label><input name="approved_files" type="number" value="0"><label>Earning $</label><input name="earning_usd" type="number" step="0.01" value="0">
<label>Target File</label><input name="target_files" type="number" value="100"><button>সংরক্ষণ করুন</button></form></section>
<section class="card"><h3>📊 Report — Team 6</h3><button class="secondary" onclick="exportCsv()">CSV Download</button>
<table><tr><th>ID</th><th>নাম</th><th>Account</th><th>Attendance</th><th>HW Yes/Total</th><th>HW No</th><th>Classwork Yes/Total</th></tr>
${adminData.roster.map(r=>{const c=countsFor(r.id,r.team);const a=adminData.accounts.find(x=>String(x.id)===String(r.id));
return `<tr><td>${esc(r.id)}</td><td>${esc(r.name)}</td><td>${a?esc(a.status):'register করেনি'}</td><td>${c.pct}% (${c.present}/${c.total})</td><td>${c.hw.y}/${c.hw.t}</td><td>${c.hw.n}</td><td>${c.cw.y}/${c.cw.t}</td></tr>`}).join('')}</table></section>
<section class="card"><h3>📝 HW/Classwork জমার বিস্তারিত (শুধু Admin)</h3>
${adminData.assignments.map(a=>{const s=a.submissions||[];return `<article><b>${esc(a.team)} — ${esc(a.type)}: ${esc(a.title)}</b>
<p>Yes ${s.filter(v=>v.status==='Yes').length} • No ${s.filter(v=>v.status==='No').length}</p>
${s.length?`<table><tr><th>ID</th><th>অবস্থা</th><th>কারণ / Proof</th></tr>${s.map(v=>`<tr><td>${esc(v.id)}</td><td>${esc(v.status)}</td><td>${esc(v.reason)} ${v.proof?'<a href="'+esc(v.proof)+'" target="_blank">Proof</a>':''}</td></tr>`).join('')}</table>`:''}</article>`}).join('<hr>')}</section>`;
const renderAtt=()=>{const team=$('#attTeam').value;
const people=team==='Team 6'?adminData.roster:adminData.accounts.filter(a=>a.team===team&&a.status==='approved');
$('#attList').innerHTML=people.length?people.map(p=>`<label style="display:block;padding:6px 0"><input type="checkbox" name="present" value="${esc(p.id)}" style="width:auto"> ${esc(p.id)} — ${esc(p.name)} (Present)</label>`).join(''):'<p>এই team-এ কেউ নেই।</p>'};
$('#attTeam').onchange=renderAtt;renderAtt();
$('#ann').onsubmit=async e=>{e.preventDefault();await adminAction('announce',Object.fromEntries(new FormData(e.target)))};
$('#asg').onsubmit=async e=>{e.preventDefault();await adminAction('assignment',Object.fromEntries(new FormData(e.target)))};
$('#att').onsubmit=async e=>{e.preventDefault();const f=new FormData(e.target);const team=f.get('team');
const people=team==='Team 6'?adminData.roster:adminData.accounts.filter(a=>a.team===team&&a.status==='approved');
await adminAction('attendance',{date:f.get('date'),team,ids:people.map(p=>String(p.id)),present:f.getAll('present').map(String)})}}
function exportCsv(){const rows=[['ID','Name','Gmail','Team','Account','Attendance %','Present','Total','HW Yes','HW No','HW Total','Classwork Yes','Classwork Total']];
adminData.roster.forEach(r=>{const c=countsFor(r.id,r.team);const a=adminData.accounts.find(x=>String(x.id)===String(r.id));
rows.push([r.id,r.name,r.gmail,r.team,a?a.status:'not registered',c.pct,c.present,c.total,c.hw.y,c.hw.n,c.hw.t,c.cw.y,c.cw.t])});
const blob=new Blob([rows.map(r=>r.map(x=>'"'+String(x??'').replaceAll('"','""')+'"').join(',')).join('\n')],{type:'text/csv'});
const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download='team6-report.csv';a.click()}
async function home(){if(!session)return landing();
try{if(session.role==='admin')await refreshAdmin();else await refreshStudent()}catch(e){logout()}}
if(session)home();else landing();
