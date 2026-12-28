/* ============================================================
   AI Automation & Earning Centre — Student Portal
   Sections: 1 Core  2 UI helpers  3 Landing/Auth
             4 Student  5 Admin  6 Report/Boot
   Backend: Supabase RPC (student sees only own data; admin all)
   ============================================================ */

/* ---------- 1. Core ---------- */
let session=JSON.parse(sessionStorage.getItem('aace_session')||'null');
let bundle=null, adminData=null;
let studentTab='overview', adminTab='overview';
let adminReportTeam='সবাই', adminAttTeam='সবাই';
let adminSearch='', adminStatusFilter='সবাই';
let TEAMS=['Team 1','Team 2','Team 3','Team 4','Team 5','Team 6'];
const $=s=>document.querySelector(s);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
/* Legacy hash (শুধু পুরোনো login যাচাইয়ের জন্য; নতুন password-এ ব্যবহার নয়) */
async function hash(t){const b=await crypto.subtle.digest('SHA-256',new TextEncoder().encode('aace:'+t));return [...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('')}
/* PBKDF2-SHA256, 210k iterations. Salt: student = ID+Gmail, admin = আলাদা fixed salt */
async function pbkdf2Hash(password,salt){
  const key=await crypto.subtle.importKey('raw',new TextEncoder().encode(password),'PBKDF2',false,['deriveBits']);
  const bits=await crypto.subtle.deriveBits({name:'PBKDF2',salt:new TextEncoder().encode(salt),iterations:210000,hash:'SHA-256'},key,256);
  return 'pbkdf2$210000$'+[...new Uint8Array(bits)].map(x=>x.toString(16).padStart(2,'0')).join('');
}
const studentSalt=(id,gmail)=>'aace-student:'+String(id||'').trim().toLowerCase()+':'+String(gmail||'').trim().toLowerCase();
const hashStudent=(pw,id,gmail)=>pbkdf2Hash(pw,studentSalt(id,gmail));
const hashAdmin=pw=>pbkdf2Hash(pw,'aace-admin:ai-automation-earning-centre');
/* Admin login: নির্দিষ্ট Admin Gmail + password (password backend-এ hash যাচাই হয়) */
const ADMIN_GMAIL='md.sonet.mia01@gmail.com';
const isAuthFail=msg=>/মেলেনি|ভুল password/.test(String(msg||''));
/* শুধু http/https link-ই href হবে (javascript: ইত্যাদি বাদ) */
function safeUrl(u){
  try{const x=new URL(String(u||'').trim());return (x.protocol==='http:'||x.protocol==='https:')?x.href:''}catch(e){return ''}
}
const validId=id=>/^[A-Za-z0-9_-]{2,32}$/.test(String(id||'').trim());
const validGmail=g=>/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(String(g||'').trim());
const validWhatsapp=w=>/^\+?[0-9]{10,15}$/.test(String(w||'').replace(/[\s-]/g,''));
function dhakaToday(){
  return new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Dhaka',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
}
async function rpc(fn,args={},userToken){
  let r;
  try{
    r=await fetch(window.SUPABASE_URL+'/rest/v1/rpc/'+fn,{method:'POST',
      headers:{'apikey':window.SUPABASE_ANON_KEY,'Authorization':'Bearer '+(userToken||window.SUPABASE_ANON_KEY),'Content-Type':'application/json'},
      body:JSON.stringify(args),signal:AbortSignal.timeout(20000)});
  }catch(e){
    throw new Error('Server সাড়া দিচ্ছে না। কিছুক্ষণ পর আবার চেষ্টা করুন।');
  }
  const t=await r.text(); let d; try{d=JSON.parse(t)}catch{d={ok:false,msg:t}}
  if(!r.ok) throw new Error(d.message||d.msg||('Server error '+r.status));
  return d;
}
function nav(){
  $('#nav').innerHTML=session
    ? `<button class="secondary" onclick="home()">Dashboard</button><button onclick="logout()">Logout (${esc(session.name)})</button>`
    : `<button class="secondary" onclick="loginView()">Login</button><button class="gold" onclick="registerView()">Register</button><button class="secondary" onclick="adminView()">Admin</button>`;
}
function logout(){session=null;bundle=null;adminData=null;studentTab='overview';adminTab='overview';sessionStorage.removeItem('aace_session');nav();landing()}
async function loadTeams(){try{const t=await rpc('public_teams');if(Array.isArray(t)&&t.length)TEAMS=t}catch(e){}}
/* Google Login (Supabase Auth): provider চালু থাকলে Google-এ পাঠায়;
   ফিরে এলে #access_token থেকে google_login RPC — নতুন user pending,
   Admin approve না করলে access নেই। */
function googleLogin(){
  const back=location.origin+location.pathname;
  location.href=window.SUPABASE_URL+'/auth/v1/authorize?provider=google&redirect_to='+encodeURIComponent(back);
}
function googleBtnHtml(){
  return `<p><button type="button" class="google-btn" onclick="googleLogin()">
    <span class="g-mark" aria-hidden="true">G</span> Google দিয়ে Login</button></p>
    <p><small>Google দিয়ে এলেও Admin approve না করা পর্যন্ত access পাবেন না। নতুন হলে আপনার নাম, Gmail ও ছবি Admin-এর কাছে approval-এর জন্য যাবে।</small></p>`;
}
async function handleGoogleReturn(){
  const h=new URLSearchParams(location.hash.replace(/^#/,''));
  const token=h.get('access_token');
  const err=h.get('error_description')||h.get('error');
  if(!token&&!err)return false;
  history.replaceState(null,'',location.pathname+location.search);
  if(err||!token){
    nav();$('#app').innerHTML=`<div class="auth-wrap"><section class="card">
      ${sectionHead('Google Login','Student Login')}
      <p class="err">Google login চালু হয়নি বা বাতিল হয়েছে। Admin-কে জানান, অথবা Unique ID + Gmail + password দিয়ে login করুন।</p>
      <p><button onclick="loginView()">Password দিয়ে Login</button></p></section></div>`;
    return true;
  }
  try{
    const r=await rpc('google_login',{},token);
    if(!r.ok){
      nav();const me=r.me||{};
      $('#app').innerHTML=`<div class="auth-wrap"><section class="card">
        ${sectionHead('Google Login','Approval বাকি')}
        ${me.photo?`<p><img src="${esc(safeUrl(me.photo))}" alt="" width="72" height="72" style="border-radius:50%"></p>`:''}
        ${me.name?`<p><b>${esc(me.name)}</b>${me.gmail?' — '+esc(me.gmail):''}</p>`:''}
        <p>${esc(r.msg||'Admin-এর approval-এর অপেক্ষায় আছে।')}</p>
        <p><button class="secondary" onclick="landing()">Home-এ ফিরুন</button></p></section></div>`;
      return true;
    }
    bundle=r;
    session={role:'student',auth:'google',token:token,id:r.me.id,name:r.me.name,
             team:r.me.team,gmail:r.gmail||''};
    sessionStorage.setItem('aace_session',JSON.stringify(session));
    studentTab='overview';studentHome();
  }catch(e){
    nav();$('#app').innerHTML=`<div class="auth-wrap"><section class="card">
      ${sectionHead('Google Login','Student Login')}
      <p class="err">Google login সম্পন্ন হয়নি: ${esc(e.message)}</p>
      <p><button onclick="loginView()">Password দিয়ে Login</button></p></section></div>`;
  }
  return true;
}
function teamOptions(selected){return TEAMS.map(t=>`<option ${t===selected?'selected':''}>${esc(t)}</option>`).join('')}

/* ---------- 2. UI helpers: tabs, accordion, progress ---------- */
function tabsHtml(tabs,active,fn){
  return `<div class="tabs" role="tablist">${tabs.map(([key,label])=>
    `<button role="tab" class="${key===active?'active':''}" onclick="${fn}('${key}')">${label}</button>`).join('')}</div>`;
}
/* “যোগ করুন” — শুধু heading দেখা যাবে; heading-এ click/touch করলে options খুলবে */
function acc(title,body,inner){
  return `<details class="acc${inner?' inner':''}"><summary><span>${title}</span><span class="acc-plus" aria-hidden="true">+</span></summary><div class="acc-body">${body}</div></details>`;
}
function sectionHead(title,kicker){
  return `<div class="section-head"><h3>${title}</h3>${kicker?`<span class="kicker">${kicker}</span>`:''}</div>`;
}
function statCard(value,label,pct){
  return `<div class="card stat-card"><div class="stat">${value}</div><div class="stat-label">${label}</div>${
    pct==null?'':`<div class="mini-bar"><i style="--pct:${Math.max(0,Math.min(100,pct))}%"></i></div>`}</div>`;
}
function levelText(pct){
  if(pct>=100)return 'লক্ষ্য পূরণ হয়েছে';
  if(pct>=75)return 'লক্ষ্যের খুব কাছে';
  if(pct>=50)return 'অর্ধেক পথ অতিক্রম';
  if(pct>=25)return 'ভালো অগ্রগতি চলছে';
  if(pct>0)return 'যাত্রা শুরু হয়েছে';
  return 'এখনো শুরু হয়নি';
}
/* Unique milestone progress bar: animated gradient, shine, marker bubble, 0–100 milestone dots */
function progressBar(pct,leftLabel,rightLabel){
  pct=Math.max(0,Math.min(100,Math.round(pct||0)));
  const dots=[0,25,50,75,100].map(m=>
    `<span class="milestone-dot${pct>=m?' done':''}" style="left:${m}%"></span>`).join('');
  return `<div class="progress-block">
    <div class="progress-top"><span class="progress-level">${levelText(pct)}</span><span class="progress-pct">${pct}%</span></div>
    <div class="milestone-bar" role="progressbar" aria-valuenow="${pct}" aria-valuemin="0" aria-valuemax="100">
      <div class="milestone-fill" style="--pct:${pct}%"></div>${dots}
      <span class="milestone-marker" style="--pct:${pct}%;left:${pct}%">${pct}%</span>
    </div>
    <div class="milestone-scale"><span>${esc(leftLabel||'0')}</span><span>25</span><span>50</span><span>75</span><span>${esc(rightLabel||'100')}</span></div>
  </div>`;
}
/* Overall progress ring (SVG donut) */
function progressRing(pct,label){
  pct=Math.max(0,Math.min(100,Math.round(pct||0)));
  const off=(339.3*(1-pct/100)).toFixed(1);
  return `<div class="ring" role="img" aria-label="${esc(label)} ${pct}%">
    <svg width="132" height="132" viewBox="0 0 132 132">
      <defs><linearGradient id="ringGrad" x1="0" y1="0" x2="1" y2="1">
        <stop offset="0" stop-color="#2b2720"/><stop offset=".6" stop-color="#b8912a"/><stop offset="1" stop-color="#e3c878"/>
      </linearGradient></defs>
      <circle class="ring-bg" cx="66" cy="66" r="54"></circle>
      <circle class="ring-fg" cx="66" cy="66" r="54" style="--off:${off}"></circle>
    </svg>
    <div class="ring-center"><b>${pct}%</b><span>${esc(label)}</span></div>
  </div>`;
}
function annHtml(list){
  const sorted=[...(list||[])].sort((x,y)=>(y.pinned?1:0)-(x.pinned?1:0));
  return `<section class="card notice">${sectionHead('নোটিশ')}${
    sorted.length?sorted.map(a=>`<article>
      ${a.pinned?'<span class="badge gold">📌 Pin করা</span> ':''}<span class="notice-title">${esc(a.title)}</span> <span class="badge">${esc(a.team)}</span>
      <small>${esc(String(a.created_at||a.date||'').slice(0,10))}</small><p>${esc(a.body)}</p></article>`).join('')
    :'<p>কোনো নোটিশ নেই।</p>'}</section>`;
}
function statusBadge(s){
  const map={approved:'',pending:'gold',suspended:'red',terminated:'red',rejected:'grey'};
  return `<span class="badge ${map[s]||'grey'}">${esc(s)}</span>`;
}

function classInfoHtml(info){
  info=info||{};
  const meet=safeUrl(info.meet_link);
  return `<section class="card">${sectionHead('Class Schedule ও Meet Link','Class')}
    <p><b>Schedule:</b> ${info.class_schedule?esc(info.class_schedule):'Admin এখনো schedule বসাননি।'}</p>
    <p><b>Fixed Meet Link:</b> ${meet?'<a href="'+esc(meet)+'" target="_blank" rel="noopener">Class-এ Join করুন</a>':'Admin এখনো Meet link বসাননি।'}</p>
  </section>`;
}
function resourcesHtml(list){
  return `<section class="card">${sectionHead('Recordings ও Slides','Resources')}${
    list&&list.length?list.map(r=>`<article><b>${esc(r.title)}</b> <span class="badge">${esc(r.kind||'Resource')}</span> <span class="badge">${esc(r.team||'সবাই')}</span>
      ${safeUrl(r.url)?'<p><a href="'+esc(safeUrl(r.url))+'" target="_blank" rel="noopener">খুলুন</a></p>':'<p>'+esc(r.url||'')+'</p>'}</article>`).join('')
    :'<p>এখনো কোনো recording বা slide যোগ করা হয়নি।</p>'}</section>`;
}
function deadlinePassed(a){
  if(!a||!a.deadline)return false;
  return dhakaToday()>String(a.deadline).slice(0,10);
}

/* ---------- 3. Landing / Auth ---------- */
async function landing(){
  nav();await loadTeams();
  $('#app').innerHTML=`
  <section class="hero-fly" aria-label="AI Automation &amp; Earning Centre — Student Portal">
    <div class="hero-fly-text">
      <div class="fly-kicker">IT'S TIME TO</div>
      <h1 class="fly-title">FLY</h1>
      <div class="fly-motto"><span class="fly-rule"></span><span>Learn <i>•</i> Create <i>•</i> Earn</span><span class="fly-rule"></span></div>
    </div>
  </section>
  <section class="card">${sectionHead('Course ও Admission','AI Automation & Earning Centre')}
    <p>সম্পূর্ণ <b>online-only</b> প্রশিক্ষণ — ক্লাস ১ থেকে ২০। PC/Laptop ও Wi-Fi অবশ্যই লাগবে, mobile দিয়ে হবে না।</p>
    <div class="grid">
      ${statCard('Free','শিক্ষার্থী ও বেকারদের জন্য')}
      ${statCard('৳1,000','চাকরিজীবী / ব্যবসায়ী / গৃহিণীদের registration (অগ্রিম)')}
      ${statCard('$30','প্রথম income থেকে honorarium (সবার জন্য)')}
    </div>
    <p>ভর্তি ও তথ্যের জন্য: <a href="mailto:aiautomationcentre@gmail.com">aiautomationcentre@gmail.com</a> • WhatsApp: 01797953059</p>
    <p><button onclick="registerView()">Register করুন</button> <button class="secondary" onclick="loginView()">Student Login</button></p>
    ${googleBtnHtml()}
  </section>`;
}
async function registerView(){
  nav();await loadTeams();
  $('#app').innerHTML=`<div class="auth-wrap"><section class="card">
    ${sectionHead('Register করুন','New Account')}
    <form id="f"><div class="form-grid">
      <div><label>নাম</label><input name="name" required autocomplete="name"></div>
      <div><label>Unique ID</label><input name="id" required placeholder="আপনার Unique ID"></div>
      <div><label>Gmail</label><input name="gmail" type="email" required autocomplete="email"></div>
      <div><label>WhatsApp নম্বর</label><input name="whatsapp" required autocomplete="tel"></div>
      <div><label>Team</label><select name="team">${teamOptions('Team 6')}</select></div>
      <div><label>Password বসান (কমপক্ষে ৮ অক্ষর)</label><input name="password" type="password" required minlength="8" autocomplete="new-password"></div>
      <div><label>Password আবার লিখুন</label><input name="confirm" type="password" required minlength="8" autocomplete="new-password"></div>
      <div class="full"><label>ঠিকানা / বিস্তারিত তথ্য</label><textarea name="details"></textarea></div>
    </div>
    <p><small>Unique ID ও Gmail সেন্টারের তালিকার সাথে হুবহু মিলতে হবে। না মিললে register হবে না — তখন Admin-এর সাথে যোগাযোগ করুন।</small></p>
    <button>Register জমা দিন</button></form><p class="err" id="msg"></p>
    ${googleBtnHtml()}
    <p><small>আগে থেকে account থাকলে <a href="#" onclick="loginView();return false">Login করুন</a>।</small></p>
  </section></div>`;
  $('#f').onsubmit=async e=>{
    e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
    if(!validId(d.id)){$('#msg').textContent='Unique ID ঠিক নয় (শুধু ইংরেজি অক্ষর, সংখ্যা, - ও _ চলবে)।';return}
    if(!validGmail(d.gmail)){$('#msg').textContent='সঠিক Gmail লিখুন।';return}
    if(!validWhatsapp(d.whatsapp)){$('#msg').textContent='সঠিক WhatsApp নম্বর লিখুন।';return}
    if(d.password.length<8){$('#msg').textContent='Password কমপক্ষে ৮ অক্ষরের হতে হবে।';return}
    if(d.password!==d.confirm){$('#msg').textContent='দুইবার লেখা password মেলেনি।';return}
    try{
      const r=await rpc('register_student',{p_id:d.id.trim(),p_name:d.name,p_gmail:d.gmail.trim().toLowerCase(),p_whatsapp:d.whatsapp,p_team:d.team,p_details:d.details,p_hash:await hashStudent(d.password,d.id,d.gmail)});
      if(!r.ok){$('#msg').textContent=r.msg;return}
      $('#app').innerHTML=`<div class="auth-wrap"><section class="card ok"><h2>ধন্যবাদ, ${esc(d.name)}</h2>
        <p>Registration জমা হয়েছে। Admin approve করলে login করতে পারবেন।</p>
        ${r.roster?(r.match?'<p>✓ ID ও Gmail তালিকার সাথে মিলেছে।</p>':'<p>⚠ ID/Gmail তালিকার সাথে পুরো মেলেনি — Admin যাচাই করবেন।</p>')
                  :'<p>⚠ এই ID তালিকায় নেই — Admin যাচাই করবেন।</p>'}
        <p><button onclick="loginView()">Login পেজে যান</button></p></section></div>`;
    }catch(err){$('#msg').textContent=err.message}
  };
}
function loginView(){
  nav();
  $('#app').innerHTML=`<div class="auth-wrap"><section class="card">
    ${sectionHead('শিক্ষার্থী Login','Student Login')}
    <form id="f">
      <label>Unique ID</label><input name="id" required autocomplete="username">
      <label>Gmail</label><input name="gmail" type="email" required autocomplete="email">
      <label>Password</label><input name="password" type="password" required autocomplete="current-password">
      <button>Login</button>
    </form><p class="err" id="msg"></p>
    ${googleBtnHtml()}
    <p><small>Account না থাকলে <a href="#" onclick="registerView();return false">Register করুন</a>। Password ভুলে গেলে Admin-এর কাছে reset চাইতে হবে।</small></p>
  </section></div>`;
  $('#f').onsubmit=async e=>{
    e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
    try{
      const id=d.id.trim(),gmail=d.gmail.trim().toLowerCase();
      let h=await hashStudent(d.password,id,gmail);
      let r=await rpc('student_bundle',{p_id:id,p_gmail:gmail,p_hash:h});
      if(!r.ok&&isAuthFail(r.msg)){
        const legacy=await hash(d.password);
        const r2=await rpc('student_bundle',{p_id:id,p_gmail:gmail,p_hash:legacy});
        if(r2.ok){
          r=r2;
          try{const up=await rpc('change_password',{p_id:id,p_gmail:gmail,p_old_hash:legacy,p_new_hash:h});
            if(!up.ok)h=legacy;}catch(e){h=legacy}
        }else r=r2;
      }
      if(!r.ok){$('#msg').textContent=r.msg;return}
      bundle=r;session={role:'student',id:r.me.id,name:r.me.name,team:r.me.team,gmail:gmail,hash:h};
      sessionStorage.setItem('aace_session',JSON.stringify(session));studentTab='overview';studentHome();
    }catch(err){$('#msg').textContent=err.message}
  };
}
function adminView(){
  nav();
  $('#app').innerHTML=`<div class="auth-wrap"><section class="card">
    ${sectionHead('Admin Login','Administration')}
    <div class="warn">শুধু Admin-এর জন্য। Gmail ও password কারো সাথে share করবেন না।</div>
    <form id="f"><label>Admin Gmail</label><input name="gmail" type="email" required autocomplete="username" placeholder="Admin Gmail">
    <label>Admin password</label><input name="password" type="password" required autocomplete="current-password">
    <button>Admin-এ ঢুকুন</button></form><p class="err" id="msg"></p>
  </section></div>`;
  $('#f').onsubmit=async e=>{
    e.preventDefault();const fd=new FormData(e.target);
    const gmail=String(fd.get('gmail')||'').trim().toLowerCase(),pw=fd.get('password');
    if(gmail!==ADMIN_GMAIL){$('#msg').textContent='Admin Gmail মেলেনি।';return}
    try{
      let h=await hashAdmin(pw);
      let r=await rpc('admin_bundle',{p_hash:h});
      if(!r.ok&&isAuthFail(r.msg)){
        const legacy=await hash(pw);
        const r2=await rpc('admin_bundle',{p_hash:legacy});
        if(r2.ok){
          r=r2;
          try{
            const up=await rpc('admin_action',{p_hash:legacy,p_action:'change_admin_password',p_payload:{new_hash:h}});
            if(!up.ok)h=legacy;
          }catch(e){h=legacy}
        }else r=r2;
      }
      if(!r.ok){$('#msg').textContent=r.msg;return}
      adminData=r;session={role:'admin',name:'Admin',gmail:gmail,hash:h};
      sessionStorage.setItem('aace_session',JSON.stringify(session));adminTab='overview';adminHome();
    }catch(err){$('#msg').textContent=err.message}
  };
}

/* ---------- 4. Student (নিজের তথ্য শুধু নিজে) ---------- */
async function refreshStudent(){
  bundle=session.auth==='google'
    ? await rpc('google_student_bundle',{},session.token)
    : await rpc('student_bundle',{p_id:session.id,p_gmail:session.gmail,p_hash:session.hash});
  if(!bundle.ok)throw new Error(bundle.msg||'Login ঠিক নেই।');
  studentHome();
}
function myCounts(){
  let hw={y:0,n:0,t:0},cw={y:0,n:0,t:0};
  (bundle.assignments||[]).forEach(a=>{const c=a.type==='HW'?hw:cw;c.t++;
    if(a.my?.status==='Yes')c.y++;if(a.my?.status==='No')c.n++});
  const att=bundle.attendance||[];const present=att.filter(x=>x.present).length;
  return{hw,cw,present,total:att.length,pct:att.length?Math.round(present/att.length*100):0};
}
function myMicro(){
  const m=bundle.microstock||[];
  return{m,
    tf:m.reduce((a,x)=>a+(x.total_files||0),0),
    af:m.reduce((a,x)=>a+(x.approved_files||0),0),
    earn:m.reduce((a,x)=>a+Number(x.earning_usd||0),0),
    target:m.reduce((a,x)=>a+(x.target_files||100),0)};
}
function setStudentTab(t){studentTab=t;studentHome();window.scrollTo({top:0,behavior:'smooth'})}
function studentHome(){
  nav();const c=myCounts();const ms=myMicro();
  const tabs=[['overview','সারসংক্ষেপ'],['class','Class ও Resources'],['notice','নোটিশ'],['attendance','Attendance'],
              ['work','HW ও Classwork'],['microstock','Microstock']];
  let body='';
  if(studentTab==='overview'){
    const overallPct=ms.target?ms.tf/ms.target*100:0;
    body=`<div class="tab-panel">
      <div class="grid">
        ${statCard(c.pct+'%','আমার Attendance ('+c.present+'/'+c.total+' দিন Present)',c.pct)}
        ${statCard(c.hw.y+'/'+c.hw.t,'আমার HW Yes (No '+c.hw.n+')',c.hw.t?c.hw.y/c.hw.t*100:0)}
        ${statCard(c.cw.y+'/'+c.cw.t,'আমার Classwork Yes (No '+c.cw.n+')',c.cw.t?c.cw.y/c.cw.t*100:0)}
        ${statCard('$'+ms.earn.toFixed(2),'আমার মোট Microstock Earning')}
      </div>
      <section class="card">${sectionHead('আমার Microstock অগ্রগতি','My Progress')}
        <div class="ring-wrap">${progressRing(overallPct,'মোট অগ্রগতি')}
          <div style="flex:1;min-width:240px">
            <p><b>মোট File:</b> ${ms.tf} / Target ${ms.target} &nbsp;•&nbsp; <b>Approved:</b> ${ms.af} &nbsp;•&nbsp; <b>Earning:</b> $${ms.earn.toFixed(2)}</p>
            ${progressBar(overallPct,'0 file','Target '+ms.target)}
            <p><button class="secondary small" onclick="setStudentTab('microstock')">Microstock বিস্তারিত দেখুন</button></p>
          </div>
        </div>
      </section>
      ${annHtml(bundle.announcements)}
      ${session.auth==='google'?'<section class="card"><p>আপনি Google দিয়ে login করেছেন — password লাগবে না।</p></section>':acc('Password বদলান',`
        <form onsubmit="changeStudentPassword(event)"><div class="form-grid">
          <div><label>বর্তমান Password</label><input name="current" type="password" required autocomplete="current-password"></div>
          <div><label>নতুন Password (কমপক্ষে ৮ অক্ষর)</label><input name="next" type="password" required minlength="8" autocomplete="new-password"></div>
          <div><label>নতুন Password আবার লিখুন</label><input name="confirm" type="password" required minlength="8" autocomplete="new-password"></div>
        </div><button>Password বদলান</button></form>`)}
    </div>`;
  }else if(studentTab==='class'){
    body=`<div class="tab-panel">${classInfoHtml(bundle.class_info)}${resourcesHtml(bundle.resources)}</div>`;
  }else if(studentTab==='notice'){
    body=`<div class="tab-panel">${annHtml(bundle.announcements)}</div>`;
  }else if(studentTab==='attendance'){
    body=`<div class="tab-panel"><section class="card">${sectionHead('আমার Attendance','Attendance')}
      <div class="grid">${statCard(c.pct+'%','উপস্থিতির হার',c.pct)}${statCard(c.present,'দিন Present')}${statCard(c.total-c.present,'দিন Absent')}</div>
      ${progressBar(c.pct,'0%','100%')}
      ${bundle.attendance.length?`<div class="table-wrap"><table><thead><tr><th>তারিখ</th><th>Class</th><th>অবস্থা</th></tr></thead><tbody>
        ${bundle.attendance.map(x=>`<tr><td>${esc(x.date)}</td><td>${esc(x.session||'Class')}</td><td>${x.present?'<span class="badge">Present</span>':'<span class="badge red">Absent</span>'}</td></tr>`).join('')}
        </tbody></table></div>`
        :'<p>এখনো attendance দেওয়া হয়নি। Attendance Admin/Trainer দেবেন।</p>'}
    </section></div>`;
  }else if(studentTab==='work'){
    body=`<div class="tab-panel"><section class="card">${sectionHead('আমার HW ও Classwork','Assignments')}
      <div class="grid">
        ${statCard(c.hw.y+'/'+c.hw.t,'HW Yes (No '+c.hw.n+')',c.hw.t?c.hw.y/c.hw.t*100:0)}
        ${statCard(c.cw.y+'/'+c.cw.t,'Classwork Yes (No '+c.cw.n+')',c.cw.t?c.cw.y/c.cw.t*100:0)}
      </div>
      ${(bundle.assignments||[]).map(a=>`<article class="card flat">
        <b>${esc(a.type)}: ${esc(a.title)}</b>
        ${a.deadline?`<span class="badge gold">শেষ সময় ${esc(a.deadline)}</span>`:''}
        ${a.note?`<p><small>${esc(a.note)}</small></p>`:''}
        ${a.my?`<p class="ok">আমার জমা: <b>${esc(a.my.status)}</b>${a.my.reason?' — '+esc(a.my.reason):''}${safeUrl(a.my.proof)?' — <a href="'+esc(safeUrl(a.my.proof))+'" target="_blank" rel="noopener">Proof</a>':(a.my.proof?' — '+esc(a.my.proof):'')}</p>
        ${a.my.marks!=null?`<p><b>Marks:</b> ${esc(a.my.marks)}</p>`:''}${a.my.feedback?`<p><b>Trainer Feedback:</b> ${esc(a.my.feedback)}</p>`:''}`:''}
        ${deadlinePassed(a)?'<p class="warn">Deadline শেষ — এখন আর জমা দেওয়া যাবে না।</p>':''}
        <form data-assignment="${esc(a.id)}" onsubmit="submitWork(event)"><fieldset ${deadlinePassed(a)?'disabled':''}><div class="form-grid">
          <div><label>অবস্থা</label><select name="status"><option>Yes</option><option>No</option></select></div>
          <div><label>Proof link (Yes হলে, ঐচ্ছিক)</label><input name="proof" type="url" placeholder="https://..."></div>
          <div><label>কারণ (No হলে আবশ্যক)</label><input name="reason"></div>
        </div><button>জমা দিন</button></fieldset></form>
      </article>`).join('')||'<p>কোনো কাজ নেই।</p>'}
    </section></div>`;
  }else if(studentTab==='microstock'){
    body=`<div class="tab-panel"><section class="card">${sectionHead('আমার Microstock','Microstock')}
      <div class="grid">
        ${statCard('$'+ms.earn.toFixed(2),'আমার মোট Earning')}
        ${statCard(ms.tf,'আমার মোট File')}
        ${statCard(ms.af,'Approved File')}
        ${statCard(ms.m.length,'মোট Account')}
      </div>
      ${ms.m.length?ms.m.map(x=>{
        const pct=(x.total_files||0)/Math.max(x.target_files||100,1)*100;
        return `<article class="card flat">
          <b style="font-size:1.12rem">${esc(x.label)}</b> <span class="badge">${esc(x.platform)}</span>
          <p>File: <b>${x.total_files}</b> / Target ${x.target_files||100} &nbsp;•&nbsp; Approved: <b>${x.approved_files}</b> &nbsp;•&nbsp; Earning: <b>$${Number(x.earning_usd||0).toFixed(2)}</b></p>
          ${progressBar(pct,'0 file','Target '+(x.target_files||100))}
        </article>`}).join('')
        :'<p>এখনো কোনো Microstock account যোগ করা হয়নি। নিচের heading-এ click করে যোগ করুন।</p>'}
    </section>
    ${acc('Microstock Account যোগ / Update করুন',`
      <form onsubmit="saveMicro(event)"><div class="form-grid">
        <div><label>Label</label><input name="label" required placeholder="Adobe Stock 1"></div>
        <div><label>Platform</label><input name="platform" value="Adobe Stock"></div>
        <div><label>Account নাম</label><input name="account_name"></div>
        <div><label>Account Gmail</label><input name="account_email" type="email"></div>
        <div><label>মোট File সংখ্যা</label><input name="total_files" type="number" min="0" value="0"></div>
        <div><label>Approved File</label><input name="approved_files" type="number" min="0" value="0"></div>
        <div><label>Earning (USD $)</label><input name="earning_usd" type="number" step="0.01" min="0" value="0"></div>
      </div><button>সংরক্ষণ করুন</button></form>`)}
    </div>`;
  }
  $('#app').innerHTML=`
    <section class="card hero">
      <span class="kicker">Student Dashboard</span>
      <h2>আসসালামু আলাইকুম, ${esc(session.name)}</h2>
      <p><span class="badge gold">${esc(session.team)}</span> <span class="badge">ID ${esc(session.id)}</span></p>
    </section>
    ${tabsHtml(tabs,studentTab,'setStudentTab')}
    ${body}`;
}
async function saveMicro(e){
  e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
  try{
    const r=session.auth==='google'
      ? await rpc('google_save_microstock',{p_label:d.label,p_platform:d.platform,p_account_name:d.account_name,p_account_email:d.account_email,
          p_total:+d.total_files,p_approved:+d.approved_files,p_earning:+d.earning_usd},session.token)
      : await rpc('save_microstock',{p_id:session.id,p_gmail:session.gmail,p_hash:session.hash,
          p_label:d.label,p_platform:d.platform,p_account_name:d.account_name,p_account_email:d.account_email,
          p_total:+d.total_files,p_approved:+d.approved_files,p_earning:+d.earning_usd});
    if(!r.ok){alert(r.msg);return}
    await refreshStudent();
  }catch(err){alert(err.message)}
}
async function submitWork(e){
  e.preventDefault();const aid=e.target.dataset.assignment;const d=Object.fromEntries(new FormData(e.target));
  if(d.status==='No'&&!d.reason.trim()){alert('No দিলে কারণ লিখতেই হবে।');return}
  if(d.proof&&d.proof.trim()&&!safeUrl(d.proof)){alert('Proof link অবশ্যই http:// বা https:// দিয়ে শুরু হতে হবে।');return}
  try{
    const r=session.auth==='google'
      ? await rpc('google_submit_work',{p_assignment:aid,p_status:d.status,p_reason:d.reason,p_proof:d.proof},session.token)
      : await rpc('submit_work',{p_id:session.id,p_gmail:session.gmail,p_hash:session.hash,
          p_assignment:aid,p_status:d.status,p_reason:d.reason,p_proof:d.proof});
    if(!r.ok){alert(r.msg);return}
    await refreshStudent();
  }catch(err){alert(err.message)}
}

/* Password বদল / Admin কাজ (ID data-attribute থেকে, inline onclick-এ ID নয়) */
async function changeStudentPassword(e){
  e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
  if(d.next.length<8){alert('নতুন password কমপক্ষে ৮ অক্ষরের হতে হবে।');return}
  if(d.next!==d.confirm){alert('দুইবার লেখা নতুন password মেলেনি।');return}
  try{
    const newHash=await hashStudent(d.next,session.id,session.gmail);
    let r=await rpc('change_password',{p_id:session.id,p_gmail:session.gmail,
      p_old_hash:await hashStudent(d.current,session.id,session.gmail),p_new_hash:newHash});
    if(!r.ok&&isAuthFail(r.msg))
      r=await rpc('change_password',{p_id:session.id,p_gmail:session.gmail,
        p_old_hash:await hash(d.current),p_new_hash:newHash});
    if(!r.ok){alert(r.msg);return}
    session.hash=newHash;sessionStorage.setItem('aace_session',JSON.stringify(session));
    alert('Password বদলানো হয়েছে।');await refreshStudent();
  }catch(err){alert('Password বদলানো যায়নি: '+err.message)}
}
async function changeAdminPassword(e){
  e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
  if(d.next.length<8){alert('নতুন Admin password কমপক্ষে ৮ অক্ষরের হতে হবে।');return}
  if(d.next!==d.confirm){alert('দুইবার লেখা নতুন password মেলেনি।');return}
  const curNew=await hashAdmin(d.current),curLegacy=await hash(d.current);
  if(curNew!==session.hash&&curLegacy!==session.hash){alert('বর্তমান Admin password মেলেনি।');return}
  try{
    const newHash=await hashAdmin(d.next);
    const r=await rpc('admin_action',{p_hash:session.hash,p_action:'change_admin_password',p_payload:{new_hash:newHash}});
    if(!r.ok){alert(r.msg);return}
    session.hash=newHash;sessionStorage.setItem('aace_session',JSON.stringify(session));
    alert('Admin password বদলানো হয়েছে।');await refreshAdmin();
  }catch(err){alert('Admin password বদলানো যায়নি: '+err.message)}
}
async function resetStudentPassword(e){
  e.preventDefault();const id=e.target.dataset.id;
  const pw=new FormData(e.target).get('password');
  if(!pw||pw.length<8){alert('নতুন password কমপক্ষে ৮ অক্ষরের হতে হবে।');return}
  const a=(adminData.accounts||[]).find(x=>String(x.id)===String(id));
  if(!a){alert('শিক্ষার্থী পাওয়া যায়নি।');return}
  await adminAction('reset_password',{id,new_hash:await hashStudent(pw,id,a.gmail)});
}
function adminDecide(btn){adminAction('decide',{id:btn.dataset.id,status:btn.dataset.status})}
function adminStatusAction(btn){
  const msgs={suspend:'সাময়িক access বন্ধ করবেন?',reactivate:'আবার চালু করবেন?',
    terminate:'স্থায়ীভাবে terminate করবেন? Login আর হবে না।'};
  if(btn.dataset.action==='delete_student'){
    if(confirm('সতর্কতা: এই শিক্ষার্থীর account পুরোপুরি DELETE হয়ে যাবে — account, homework জমা, attendance ও microstock তথ্য সব মুছে যাবে। Roster তালিকায় নাম থাকবে, তাই পরে আবার register করা যাবে। সত্যিই delete করবেন?')
       &&confirm('শেষবার নিশ্চিত করুন: ID '+btn.dataset.id+' delete করবেন? এটা ফেরানো যাবে না।'))
      adminAction('delete_student',{id:btn.dataset.id});
    return;
  }
  if(btn.dataset.action==='reactivate'||confirm(msgs[btn.dataset.action]))
    adminAction(btn.dataset.action,{id:btn.dataset.id});
}
function setAdminReportTeam(t){adminReportTeam=t;adminHome()}
function setAdminAttTeam(t){adminAttTeam=t;adminHome()}
function mergedPeople(team){
  const map=new Map();
  (adminData.roster||[]).forEach(r=>map.set(String(r.id),{...r}));
  (adminData.accounts||[]).forEach(a=>{const k=String(a.id);map.set(k,{...(map.get(k)||{}),...a})});
  const all=[...map.values()];
  return team&&team!=='সবাই'?all.filter(p=>p.team===team):all;
}
function teamSelectHtml(current,fn){
  return `<label>Team বেছে নিন</label><select onchange="${fn}(this.value)">${
    ['সবাই',...TEAMS].map(t=>`<option ${t===current?'selected':''}>${esc(t)}</option>`).join('')}</select>`;
}

/* ---------- 5. Admin (সবার সব তথ্য, edit / suspend / terminate) ---------- */
async function refreshAdmin(){
  adminData=await rpc('admin_bundle',{p_hash:session.hash});
  adminHome();
}
async function adminAction(action,payload){
  try{
    const r=await rpc('admin_action',{p_hash:session.hash,p_action:action,p_payload:payload});
    if(!r.ok){alert(r.msg);return}
    await refreshAdmin();
  }catch(err){alert(err.message)}
}
async function addStudent(e){
  e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
  if(d.password&&d.password.length<8){alert('Password কমপক্ষে ৮ অক্ষরের হতে হবে।');return}
  d.hash=d.password?await hashStudent(d.password,d.id,d.gmail):'';delete d.password;
  await adminAction('add_student',d);
}
async function adminMicro(e){e.preventDefault();await adminAction('microstock_edit',Object.fromEntries(new FormData(e.target)))}
async function editStudent(e){
  e.preventDefault();const id=e.target.dataset.id;const d=Object.fromEntries(new FormData(e.target));
  await adminAction('edit',{id,...d});
}
function countsFor(id,team){
  let hw={y:0,n:0,t:0},cw={y:0,n:0,t:0};
  (adminData.assignments||[]).filter(a=>a.team===team).forEach(a=>{
    const c=a.type==='HW'?hw:cw;c.t++;
    const s=(a.submissions||[]).find(x=>String(x.id)===String(id));
    if(s?.status==='Yes')c.y++;if(s?.status==='No')c.n++});
  const att=(adminData.attendance||[]).filter(x=>String(x.id)===String(id));
  const present=att.filter(x=>x.present).length;
  return{hw,cw,present,total:att.length,pct:att.length?Math.round(present/att.length*100):0};
}
function setAdminTab(t){adminTab=t;adminHome();window.scrollTo({top:0,behavior:'smooth'})}
function adminHome(){
  nav();
  if(adminData.teams&&adminData.teams.length)TEAMS=adminData.teams;
  const pending=adminData.accounts.filter(a=>a.status==='pending');
  const tabs=[['overview','সারসংক্ষেপ'],['students','শিক্ষার্থী'+(pending.length?' ('+pending.length+')':'')],
              ['notice','নোটিশ'],['class','Class ও Resources'],['attendance','Attendance'],['work','HW ও Classwork'],
              ['microstock','Microstock'],['report','Report']];
  let body='';

  if(adminTab==='overview'){
    body=`<div class="tab-panel">
      <div class="grid">
        ${statCard(pending.length,'Approval বাকি')}
        ${statCard(adminData.accounts.filter(a=>a.status==='approved').length,'Approved শিক্ষার্থী')}
        ${statCard(adminData.roster.length,'মোট তালিকা (সব Team)')}
        ${statCard('$'+(adminData.microstock||[]).reduce((a,x)=>a+Number(x.earning_usd||0),0).toFixed(2),'সবার মোট Microstock Earning')}
      </div>
      <section class="card">${sectionHead('Team অনুযায়ী হিসাব','Teams')}
        <div class="grid">${TEAMS.map(t=>{
          const r=adminData.roster.filter(x=>x.team===t);
          const a=adminData.accounts.filter(x=>x.team===t);
          const ms=(adminData.microstock||[]).filter(x=>
            a.some(y=>String(y.id)===String(x.unique_id))||r.some(y=>String(y.id)===String(x.unique_id)));
          return `<div class="card stat-card"><div class="stat">${r.length}</div>
            <div class="stat-label"><b>${esc(t)}</b><br>তালিকায় ${r.length} জন • Account ${a.length} • Approved ${a.filter(x=>x.status==='approved').length}<br>
            Microstock earning $${ms.reduce((s,x)=>s+Number(x.earning_usd||0),0).toFixed(2)}</div></div>`}).join('')}
        </div>
      </section>
      ${acc('নতুন Team যোগ করুন',`
        <form onsubmit="event.preventDefault();adminAction('add_team',{team:new FormData(event.target).get('team')})">
          <label>Team-এর নাম</label><input name="team" required placeholder="Team 7">
          <button>Team যোগ করুন</button>
        </form>`)}
      ${acc('Admin Password বদলান',`
        <form onsubmit="changeAdminPassword(event)"><div class="form-grid">
          <div><label>বর্তমান Admin Password</label><input name="current" type="password" required autocomplete="current-password"></div>
          <div><label>নতুন Password (কমপক্ষে ৮ অক্ষর)</label><input name="next" type="password" required minlength="8" autocomplete="new-password"></div>
          <div><label>নতুন Password আবার লিখুন</label><input name="confirm" type="password" required minlength="8" autocomplete="new-password"></div>
        </div><button>Admin Password বদলান</button></form>`)}
      ${pending.length?`<section class="card">${sectionHead('Approval বাকি আছে','Pending')}
        <p>${pending.length} জন শিক্ষার্থীর registration approval-এর অপেক্ষায় আছে।</p>
        <button onclick="setAdminTab('students')">শিক্ষার্থী তালিকায় যান</button></section>`:''}
    </div>`;
  }

  else if(adminTab==='students'){
    body=`<div class="tab-panel">
      ${acc('নতুন শিক্ষার্থী যোগ করুন',`
        <form onsubmit="addStudent(event)"><div class="form-grid">
          <div><label>Unique ID</label><input name="id" required placeholder="663"></div>
          <div><label>নাম</label><input name="name" required></div>
          <div><label>Gmail</label><input name="gmail" type="email" required></div>
          <div><label>WhatsApp</label><input name="whatsapp"></div>
          <div><label>Team</label><select name="team">${teamOptions('Team 6')}</select></div>
          <div><label>Password (কমপক্ষে ৮ অক্ষর; দিলে account-সহ তৈরি হবে, না দিলে শুধু তালিকায় যোগ হবে)</label><input name="password" type="password" minlength="8"></div>
          <div><label>Account অবস্থা</label><select name="status">
            <option value="approved">Approved (সরাসরি login পারবে)</option>
            <option value="pending">Pending</option></select></div>
          <div class="full"><label>বিস্তারিত তথ্য</label><textarea name="details"></textarea></div>
        </div><button>শিক্ষার্থী যোগ করুন</button></form>`)}
      <section class="card">${sectionHead('Pending Registration','Approval')}
        ${pending.length?`<div class="table-wrap"><table><thead><tr><th>ID</th><th>নাম</th><th>Gmail</th><th>WhatsApp</th><th>Team</th><th>তালিকা মিল</th><th>কাজ</th></tr></thead><tbody>
          ${pending.map(a=>`<tr><td>${esc(a.id)}</td><td>${a.photo?'<img src="'+esc(safeUrl(a.photo))+'" alt="" width="36" height="36" style="border-radius:50%;vertical-align:middle"> ':''}${esc(a.name)}${String(a.provider||'').includes('google')?' <span class="badge gold">Google</span>':''}</td><td>${esc(a.gmail)}</td><td>${esc(a.whatsapp)}</td><td>${esc(a.team)}</td>
            <td>${a.rosterMatch?'<span class="badge">মিলেছে</span>':'<span class="badge gold">যাচাই করুন</span>'}</td>
            <td><button class="small" data-id="${esc(a.id)}" data-status="approved" onclick="adminDecide(this)">Approve</button>
                <button class="small danger" data-id="${esc(a.id)}" data-status="rejected" onclick="adminDecide(this)">Reject</button>
                <button class="small danger" data-id="${esc(a.id)}" data-action="delete_student" onclick="adminStatusAction(this)">Delete</button></td></tr>`).join('')}
          </tbody></table></div>`:'<p>কোনো pending registration নেই।</p>'}
      </section>
      <section class="card">${sectionHead('সব শিক্ষার্থীর Account','শুধু Admin')}
        <div class="form-grid">
          <div><label>Search (নাম / ID / Gmail / WhatsApp)</label><input id="adminSearch" value="${esc(adminSearch)}" placeholder="খুঁজুন..." oninput="adminSearch=this.value;adminHome();const el=document.getElementById('adminSearch');el.focus();el.setSelectionRange(el.value.length,el.value.length)"></div>
          <div><label>Status Filter</label><select onchange="adminStatusFilter=this.value;adminHome()">${['সবাই','pending','approved','suspended','terminated','rejected'].map(x=>`<option ${x===adminStatusFilter?'selected':''}>${x}</option>`).join('')}</select></div>
        </div>
        <p><small>তথ্য সম্পাদনা করতে শিক্ষার্থীর নামের নিচের heading-এ click করুন।</small></p>
        ${(()=>{const q=adminSearch.trim().toLowerCase();const list=adminData.accounts.filter(a=>(adminStatusFilter==='সবাই'||a.status===adminStatusFilter)&&(!q||[a.id,a.name,a.gmail,a.whatsapp,a.team].join(' ').toLowerCase().includes(q)));return list.length?list.map(a=>`<article class="card flat">
          <div class="person-row"><b>${esc(a.id)} — ${esc(a.name)}</b>
            <span class="badge">${esc(a.team)}</span>${statusBadge(a.status)}
            <span class="spacer">
              ${a.status==='approved'?`<button class="small danger" data-id="${esc(a.id)}" data-action="suspend" onclick="adminStatusAction(this)">সাময়িক বন্ধ (Suspend)</button>`:''}
              ${a.status==='suspended'?`<button class="small" data-id="${esc(a.id)}" data-action="reactivate" onclick="adminStatusAction(this)">আবার চালু করুন</button>`:''}
              ${a.status!=='terminated'?`<button class="small danger" data-id="${esc(a.id)}" data-action="terminate" onclick="adminStatusAction(this)">Terminate</button>`:''}
              <button class="small danger" data-id="${esc(a.id)}" data-action="delete_student" onclick="adminStatusAction(this)">Delete</button>
            </span>
          </div>
          <p><small>${a.photo?'<img src="'+esc(safeUrl(a.photo))+'" alt="" width="28" height="28" style="border-radius:50%;vertical-align:middle"> ':''}${esc(a.gmail)} • ${esc(a.whatsapp||'WhatsApp নেই')}${String(a.provider||'').includes('google')?' • <span class="badge gold">Google</span>':''}</small></p>
          ${acc('তথ্য সম্পাদনা করুন — '+esc(a.name),`
            <form data-id="${esc(a.id)}" onsubmit="editStudent(event)"><div class="form-grid">
              <div><label>নাম</label><input name="name" value="${esc(a.name)}"></div>
              <div><label>Gmail</label><input name="gmail" type="email" value="${esc(a.gmail)}"></div>
              <div><label>WhatsApp</label><input name="whatsapp" value="${esc(a.whatsapp)}"></div>
              <div><label>Team</label><select name="team">${teamOptions(a.team)}</select></div>
              <div class="full"><label>বিস্তারিত তথ্য</label><textarea name="details">${esc(a.details)}</textarea></div>
            </div><button>তথ্য সংরক্ষণ করুন</button></form>`,true)}
          ${acc('Password Reset করুন — '+esc(a.name),`
            <form data-id="${esc(a.id)}" onsubmit="resetStudentPassword(event)">
              <label>নতুন Password (কমপক্ষে ৮ অক্ষর)</label>
              <input name="password" type="password" required minlength="8" autocomplete="new-password">
              <p><small>শিক্ষার্থী password ভুলে গেলে এখান থেকে নতুন password বসিয়ে তাকে জানিয়ে দিন।</small></p>
              <button>Password Reset করুন</button></form>`,true)}
        </article>`).join(''):'<p>Search/filter-এ কোনো শিক্ষার্থী মেলেনি।</p>'})()}
      </section>
    </div>`;
  }

  else if(adminTab==='class'){
    const info=adminData.class_info||{};
    body=`<div class="tab-panel">
      ${acc('Class Schedule ও Fixed Meet Link বসান',`
        <form id="classInfo"><div class="form-grid">
          <div class="full"><label>Class Schedule</label><textarea name="class_schedule" placeholder="যেমন: সপ্তাহে ৩ দিন, রাত ৯টা">${esc(info.class_schedule||'')}</textarea></div>
          <div class="full"><label>Fixed Google Meet Link</label><input name="meet_link" type="url" placeholder="https://meet.google.com/..." value="${esc(info.meet_link||'')}"></div>
        </div><button>সংরক্ষণ করুন</button></form>`)}
      ${classInfoHtml(info)}
      ${acc('Recording / Slide যোগ করুন',`
        <form id="resourceAdd"><div class="form-grid">
          <div><label>ধরন</label><select name="kind"><option>Recording</option><option>Slide</option><option>Resource</option></select></div>
          <div><label>কাদের জন্য</label><select name="team"><option>সবাই</option>${teamOptions('')}</select></div>
          <div><label>শিরোনাম</label><input name="title" required></div>
          <div><label>Link</label><input name="url" type="url" required placeholder="https://..."></div>
        </div><button>যোগ করুন</button></form>`)}
      <section class="card">${sectionHead('সব Resources','শুধু Admin')}
        ${(adminData.resources||[]).length?(adminData.resources||[]).map(r=>`<article><b>${esc(r.title)}</b> <span class="badge">${esc(r.kind||'')}</span> <span class="badge">${esc(r.team||'সবাই')}</span>
          ${safeUrl(r.url)?'<a href="'+esc(safeUrl(r.url))+'" target="_blank" rel="noopener">খুলুন</a>':esc(r.url||'')}
          <button class="small danger" data-id="${esc(r.id)}" onclick="if(confirm('Resource মুছে ফেলবেন?'))adminAction('resource_delete',{id:this.dataset.id})">Delete</button></article>`).join('')
        :'<p>এখনো কোনো resource নেই।</p>'}
      </section>
    </div>`;
  }

  else if(adminTab==='notice'){
    body=`<div class="tab-panel">
      ${acc('নোটিশ যোগ করুন',`
        <form id="ann"><div class="form-grid">
          <div><label>কাদের কাছে যাবে</label><select name="team"><option>সবাই</option>${teamOptions('')}</select></div>
          <div><label>শিরোনাম</label><input name="title" required></div>
          <div class="full"><label>লেখা</label><textarea name="body" required></textarea></div>
        </div><button>নোটিশ প্রকাশ করুন</button></form>`)}
      <section class="card">${sectionHead('সব নোটিশ','Edit / Pin / Delete')}
        ${(adminData.announcements||[]).length?[...adminData.announcements].sort((x,y)=>(y.pinned?1:0)-(x.pinned?1:0)).map(a=>`<article class="card flat">
          ${a.pinned?'<span class="badge gold">📌 Pin করা</span> ':''}<b>${esc(a.title)}</b> <span class="badge">${esc(a.team)}</span><p>${esc(a.body)}</p>
          <button class="small secondary" data-id="${esc(a.id)}" data-pinned="${a.pinned?'1':''}" onclick="adminAction('announce_pin',{id:this.dataset.id,pinned:!this.dataset.pinned})">${a.pinned?'Unpin':'Pin'} করুন</button>
          <button class="small danger" data-id="${esc(a.id)}" onclick="if(confirm('নোটিশ মুছে ফেলবেন?'))adminAction('announce_delete',{id:this.dataset.id})">Delete</button>
          ${acc('Edit করুন — '+esc(a.title),`
            <form data-id="${esc(a.id)}" onsubmit="event.preventDefault();adminAction('announce_edit',{id:this.dataset.id,...Object.fromEntries(new FormData(this))})"><div class="form-grid">
              <div><label>কাদের কাছে যাবে</label><select name="team"><option ${a.team==='সবাই'?'selected':''}>সবাই</option>${teamOptions(a.team)}</select></div>
              <div><label>শিরোনাম</label><input name="title" required value="${esc(a.title)}"></div>
              <div class="full"><label>লেখা</label><textarea name="body" required>${esc(a.body)}</textarea></div>
            </div><button>সংরক্ষণ করুন</button></form>`,true)}
        </article>`).join(''):'<p>কোনো নোটিশ নেই।</p>'}
      </section>
    </div>`;
  }

  else if(adminTab==='attendance'){
    body=`<div class="tab-panel">
      ${acc('Attendance যোগ করুন',`
        <form id="att">
          <div class="form-grid">
            <div><label>তারিখ</label><input name="date" type="date" required value="${dhakaToday()}"></div>
            <div><label>Team</label><select name="team" id="attTeam">${teamOptions('Team 6')}</select></div>
            <div><label>Class / Session-এর নাম</label><input name="session" required value="Class" placeholder="Class 1"></div>
          </div>
          <p><small>যারা Present, তাদের নামে tick দিন। বাকিরা Absent হিসেবে count হবে।</small></p>
          <div id="attList"></div>
          <p><button>Attendance সংরক্ষণ করুন</button></p>
        </form>`)}
      <section class="card">${sectionHead('Attendance সারসংক্ষেপ','Attendance')}
        ${teamSelectHtml(adminAttTeam,'setAdminAttTeam')}
        <div class="table-wrap"><table><thead><tr><th>ID</th><th>নাম</th><th>Team</th><th>Present</th><th>মোট Class</th><th>হার</th></tr></thead><tbody>
        ${mergedPeople(adminAttTeam).map(r=>{const c=countsFor(r.id,r.team);
          return `<tr><td>${esc(r.id)}</td><td>${esc(r.name)}</td><td>${esc(r.team)}</td><td>${c.present}</td><td>${c.total}</td><td>${c.pct}%</td></tr>`}).join('')}
        </tbody></table></div>
      </section>
    </div>`;
  }

  else if(adminTab==='work'){
    body=`<div class="tab-panel">
      ${acc('নতুন HW / Classwork যোগ করুন',`
        <form id="asg"><div class="form-grid">
          <div><label>ধরন</label><select name="type"><option>HW</option><option>Classwork</option></select></div>
          <div><label>Team</label><select name="team">${teamOptions('Team 6')}</select></div>
          <div><label>শিরোনাম</label><input name="title" required></div>
          <div><label>শেষ সময়</label><input name="deadline" type="date"></div>
        </div><button>যোগ করুন</button></form>`)}
      <section class="card">${sectionHead('HW / Classwork জমার বিস্তারিত','শুধু Admin')}
        ${adminData.assignments.map(a=>{const s=a.submissions||[];
          return `<article><b>${esc(a.team)} — ${esc(a.type)}: ${esc(a.title)}</b>
            <span class="badge">Yes ${s.filter(v=>v.status==='Yes').length}</span>
            <span class="badge gold">No ${s.filter(v=>v.status==='No').length}</span>
            ${s.length?`<div class="table-wrap" style="margin-top:10px"><table><thead><tr><th>ID</th><th>অবস্থা</th><th>কারণ / Proof</th></tr></thead><tbody>
              ${s.map(v=>`<tr><td>${esc(v.id)}</td><td>${esc(v.status)}</td>
                <td>${esc(v.reason)} ${safeUrl(v.proof)?'<a href="'+esc(safeUrl(v.proof))+'" target="_blank" rel="noopener">Proof</a>':esc(v.proof||'')}
                <form data-assignment="${esc(a.id)}" data-id="${esc(v.id)}" onsubmit="event.preventDefault();adminAction('grade_submission',{assignment_id:this.dataset.assignment,id:this.dataset.id,...Object.fromEntries(new FormData(this))})">
                  <input name="marks" type="number" min="0" max="100" placeholder="Marks" value="${v.marks!=null?esc(v.marks):''}" style="max-width:90px">
                  <input name="feedback" placeholder="Feedback" value="${esc(v.feedback||'')}">
                  <button class="small">Marks/Feedback দিন</button></form></td></tr>`).join('')}
              </tbody></table></div>`:''}
          </article>`}).join('<hr>')||'<p>কোনো কাজ দেওয়া হয়নি।</p>'}
      </section>
    </div>`;
  }

  else if(adminTab==='microstock'){
    const ms=adminData.microstock||[];
    body=`<div class="tab-panel">
      <div class="grid">
        ${statCard('$'+ms.reduce((a,x)=>a+Number(x.earning_usd||0),0).toFixed(2),'সবার মোট Earning')}
        ${statCard(ms.reduce((a,x)=>a+(x.total_files||0),0),'সবার মোট File')}
        ${statCard(ms.reduce((a,x)=>a+(x.approved_files||0),0),'সবার Approved File')}
        ${statCard(ms.length,'মোট Microstock Account')}
      </div>
      <section class="card">${sectionHead('Microstock — সব শিক্ষার্থী','শুধু Admin')}
        ${ms.length?`<div class="table-wrap"><table><thead><tr><th>ID</th><th>Label</th><th>Platform</th><th>File</th><th>Approved</th><th>Earning $</th><th>Target</th><th>Progress</th></tr></thead><tbody>
          ${ms.map(x=>{const pct=Math.min(100,Math.round((x.total_files||0)/Math.max(x.target_files||100,1)*100));
            return `<tr><td>${esc(x.unique_id)}</td><td>${esc(x.label)}</td><td>${esc(x.platform)}</td><td>${x.total_files}</td>
              <td>${x.approved_files}</td><td>${Number(x.earning_usd||0).toFixed(2)}</td><td>${x.target_files||100}</td>
              <td style="min-width:130px"><b>${pct}%</b><div class="mini-bar"><i style="--pct:${pct}%"></i></div></td></tr>`}).join('')}
          </tbody></table></div>`:'<p>এখনো microstock তথ্য নেই।</p>'}
      </section>
      ${acc('Microstock তথ্য যোগ / Edit করুন (Admin)',`
        <form onsubmit="adminMicro(event)"><div class="form-grid">
          <div><label>Student ID</label><input name="id" required></div>
          <div><label>Label</label><input name="label" required placeholder="Adobe Stock 1"></div>
          <div><label>Platform</label><input name="platform" value="Adobe Stock"></div>
          <div><label>Account নাম</label><input name="account_name"></div>
          <div><label>Account Gmail</label><input name="account_email"></div>
          <div><label>মোট File</label><input name="total_files" type="number" value="0"></div>
          <div><label>Approved</label><input name="approved_files" type="number" value="0"></div>
          <div><label>Earning $</label><input name="earning_usd" type="number" step="0.01" value="0"></div>
          <div><label>Target File</label><input name="target_files" type="number" value="100"></div>
        </div><button>সংরক্ষণ করুন</button></form>`)}
    </div>`;
  }

  else if(adminTab==='report'){
    body=`<div class="tab-panel"><section class="card">${sectionHead('Report','Report')}
      ${teamSelectHtml(adminReportTeam,'setAdminReportTeam')}
      <p><button class="secondary" onclick="exportCsv()">CSV Download</button></p>
      <div class="table-wrap"><table><thead><tr><th>ID</th><th>নাম</th><th>Team</th><th>Account</th><th>Attendance</th><th>HW Yes/Total</th><th>HW No</th><th>Classwork Yes/Total</th></tr></thead><tbody>
      ${mergedPeople(adminReportTeam).map(r=>{const c=countsFor(r.id,r.team);
        const a=adminData.accounts.find(x=>String(x.id)===String(r.id));
        return `<tr><td>${esc(r.id)}</td><td>${esc(r.name)}</td><td>${esc(r.team)}</td><td>${a?statusBadge(a.status):'<span class="badge grey">register করেনি</span>'}</td>
          <td>${c.pct}% (${c.present}/${c.total})</td><td>${c.hw.y}/${c.hw.t}</td><td>${c.hw.n}</td><td>${c.cw.y}/${c.cw.t}</td></tr>`}).join('')}
      </tbody></table></div>
    </section></div>`;
  }

  $('#app').innerHTML=`
    <section class="card hero">
      <span class="kicker">Administration</span>
      <h2>Admin Dashboard</h2>
      <p>সব শিক্ষার্থীর তথ্য, approval, নোটিশ, Attendance, HW/Classwork ও Microstock — সব এখান থেকে পরিচালনা করুন।</p>
    </section>
    ${tabsHtml(tabs,adminTab,'setAdminTab')}
    ${body}`;

  /* Bind forms of the active tab only */
  const ci=$('#classInfo');
  if(ci)ci.onsubmit=async e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
    if(d.meet_link&&d.meet_link.trim()&&!safeUrl(d.meet_link)){alert('Meet link অবশ্যই https:// দিয়ে শুরু হতে হবে।');return}
    await adminAction('set_class_info',d)};
  const ra=$('#resourceAdd');
  if(ra)ra.onsubmit=async e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.target));
    if(!safeUrl(d.url)){alert('Link অবশ্যই https:// দিয়ে শুরু হতে হবে।');return}
    await adminAction('resource_add',d)};
  const ann=$('#ann');
  if(ann)ann.onsubmit=async e=>{e.preventDefault();await adminAction('announce',Object.fromEntries(new FormData(e.target)))};
  const asg=$('#asg');
  if(asg)asg.onsubmit=async e=>{e.preventDefault();await adminAction('assignment',Object.fromEntries(new FormData(e.target)))};
  const attTeam=$('#attTeam');
  if(attTeam){
    const peopleFor=team=>mergedPeople(team);
    const renderAtt=()=>{
      const people=peopleFor(attTeam.value);
      $('#attList').innerHTML=people.length
        ?people.map(p=>`<label class="att-check"><input type="checkbox" name="present" value="${esc(p.id)}"> ${esc(p.id)} — ${esc(p.name)} <span class="badge">Present</span></label>`).join('')
        :'<p>এই team-এ কেউ নেই।</p>';
    };
    attTeam.onchange=renderAtt;renderAtt();
    $('#att').onsubmit=async e=>{
      e.preventDefault();const f=new FormData(e.target);const team=f.get('team');
      await adminAction('attendance',{date:f.get('date'),team,session:(f.get('session')||'Class').trim()||'Class',
        ids:peopleFor(team).map(p=>String(p.id)),present:f.getAll('present').map(String)});
    };
  }
}

/* ---------- 6. Report export / Boot ---------- */
function exportCsv(){
  const rows=[['ID','Name','Gmail','Team','Account','Attendance %','Present','Total','HW Yes','HW No','HW Total','Classwork Yes','Classwork Total']];
  mergedPeople(adminReportTeam).forEach(r=>{
    const c=countsFor(r.id,r.team);
    const a=adminData.accounts.find(x=>String(x.id)===String(r.id));
    rows.push([r.id,r.name,r.gmail,r.team,a?a.status:'not registered',c.pct,c.present,c.total,c.hw.y,c.hw.n,c.hw.t,c.cw.y,c.cw.t]);
  });
  const blob=new Blob(['\ufeff'+rows.map(r=>r.map(x=>'"'+String(x??'').replaceAll('"','""')+'"').join(',')).join('\n')],{type:'text/csv'});
  const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download='portal-report-'+(adminReportTeam==='সবাই'?'all-teams':adminReportTeam.replace(/\s+/g,'-').toLowerCase())+'.csv';a.click();
}
async function home(){
  if(!session)return landing();
  try{
    if(session.role==='admin')await refreshAdmin();else await refreshStudent();
  }catch(e){logout()}
}
handleGoogleReturn().then(done=>{if(!done){if(session)home();else landing()}});
