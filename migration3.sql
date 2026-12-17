-- ============================================================
-- AI Automation & Earning Centre Portal — Migration 3 (P0 security fix)
-- তারিখ: 2026-12-17
--
-- কীভাবে চালাবেন:
--   1. Supabase Dashboard -> SQL Editor -> New query
--   2. এই পুরো ফাইলটা paste করে Run করুন (একবারই যথেষ্ট; আবার চালালেও ক্ষতি নেই)
--
-- ক্রম (order):
--   Frontend (GitHub Pages) আগে deploy হলেও চলবে, SQL আগে চালালেও চলবে —
--   দুটোই পুরোনো login ভাঙে না। তবে নিরাপত্তার ফিক্সগুলো (rate limit,
--   roster-match register, seed_once বন্ধ) SQL চালানোর পরই কার্যকর হবে,
--   তাই deploy-এর পরপরই SQL-টা চালিয়ে দিন।
--
-- ⚠ Admin password guard:
--   Admin password আগে থেকে সেট না থাকলে এই migration মাঝপথে থেমে যাবে
--   (lockout এড়াতে)। তখন আগে পুরোনো portal-এ একবার Admin login করে
--   password সেট করুন, তারপর এই ফাইল আবার Run করুন।
-- ============================================================

-- ---------- 0. Guard: admin_hash সেট আছে কিনা ----------
do $$
begin
  if not exists (select 1 from settings where k = 'admin_hash' and coalesce(v,'') <> '') then
    raise exception 'Admin password এখনো সেট হয়নি। আগে portal-এ একবার Admin login করে password সেট করুন, তারপর migration3.sql আবার চালান।';
  end if;
end $$;

-- ---------- 1. Login rate limiting (5 বার ভুল -> 15 মিনিট lock) ----------
create table if not exists login_attempts(
  attempt_key text primary key,
  failures int not null default 0,
  locked_until timestamptz,
  updated_at timestamptz default now()
);
alter table login_attempts enable row level security;
revoke all on login_attempts from anon, authenticated;

create or replace function login_lock_minutes(p_key text) returns int
language plpgsql security definer set search_path = public as $$
declare lu timestamptz;
begin
  select locked_until into lu from login_attempts where attempt_key = p_key;
  if lu is not null and lu > now() then
    return greatest(1, ceil(extract(epoch from (lu - now())) / 60)::int);
  end if;
  return 0;
end $$;

create or replace function record_login_failure(p_key text) returns void
language plpgsql security definer set search_path = public as $$
declare f int; lu timestamptz;
begin
  select failures, locked_until into f, lu from login_attempts where attempt_key = p_key;
  if f is null then
    insert into login_attempts(attempt_key, failures) values (p_key, 1);
    return;
  end if;
  if lu is not null and lu <= now() then
    f := 1; lu := null;               -- lock শেষ, নতুন করে গণনা
  else
    f := f + 1;
  end if;
  if f >= 5 then lu := now() + interval '15 minutes'; end if;
  update login_attempts set failures = f, locked_until = lu, updated_at = now()
   where attempt_key = p_key;
end $$;

create or replace function clear_login_failures(p_key text) returns void
language sql security definer set search_path = public as $$
  delete from login_attempts where attempt_key = p_key
$$;

revoke execute on function login_lock_minutes(text) from public, anon, authenticated;
revoke execute on function record_login_failure(text) from public, anon, authenticated;
revoke execute on function clear_login_failures(text) from public, anon, authenticated;

-- ---------- 2. Attendance: একদিনে একাধিক class/session ----------
alter table attendance add column if not exists session text not null default 'Class';
do $$
declare def text; cname text;
begin
  select pg_get_constraintdef(oid), conname into def, cname
    from pg_constraint
   where conrelid = 'attendance'::regclass and contype = 'p';
  if def is null then
    alter table attendance add primary key (class_date, session, unique_id);
  elsif def not like '%session%' then
    execute 'alter table attendance drop constraint ' || quote_ident(cname);
    alter table attendance add primary key (class_date, session, unique_id);
  end if;
end $$;

-- ---------- 3. admin_check: প্রথম caller আর password সেট করতে পারবে না ----------
create or replace function admin_check(p_hash text) returns boolean
language plpgsql security definer set search_path = public as $$
declare v text;
begin
  if login_lock_minutes('admin') > 0 then return false; end if;
  select settings.v into v from settings where k = 'admin_hash';
  if v is null or v = '' then return false; end if;
  if v = p_hash then
    perform clear_login_failures('admin');
    return true;
  end if;
  perform record_login_failure('admin');
  return false;
end $$;
revoke execute on function admin_check(text) from public, anon, authenticated;

-- ---------- 4. register_student: roster-match বাধ্যতামূলক + validation ----------
create or replace function register_student(p_id text,p_name text,p_gmail text,p_whatsapp text,p_team text,p_details text,p_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare r roster%rowtype; wa text;
begin
  if p_id is null or p_id !~ '^[A-Za-z0-9_-]{2,32}$' then
    return json_build_object('ok',false,'msg','Unique ID ঠিক নয় (শুধু ইংরেজি অক্ষর, সংখ্যা, - ও _ চলবে)।');
  end if;
  if p_gmail is null or lower(trim(p_gmail)) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return json_build_object('ok',false,'msg','সঠিক Gmail লিখুন।');
  end if;
  wa := regexp_replace(coalesce(p_whatsapp,''), '[\s-]', '', 'g');
  if wa !~ '^\+?[0-9]{10,15}$' then
    return json_build_object('ok',false,'msg','সঠিক WhatsApp নম্বর লিখুন।');
  end if;
  if coalesce(trim(p_name),'') = '' then
    return json_build_object('ok',false,'msg','নাম লিখুন।');
  end if;
  if coalesce(p_hash,'') = '' then
    return json_build_object('ok',false,'msg','Password দিন।');
  end if;
  if exists (select 1 from accounts where unique_id = p_id) then
    return json_build_object('ok',false,'msg','এই ID দিয়ে account আগেই আছে।');
  end if;
  if exists (select 1 from accounts where lower(gmail) = lower(trim(p_gmail))) then
    return json_build_object('ok',false,'msg','এই Gmail দিয়ে account আগেই আছে।');
  end if;
  select * into r from roster
   where unique_id = p_id and lower(coalesce(gmail,'')) = lower(trim(p_gmail));
  if r.unique_id is null then
    return json_build_object('ok',false,'msg','এই Unique ID ও Gmail সেন্টারের তালিকার সাথে মেলেনি। তথ্য ঠিক করে আবার চেষ্টা করুন, না হলে Admin-এর সাথে যোগাযোগ করুন।');
  end if;
  -- Team তালিকা থেকেই নেওয়া হয়, যাতে ভুল team বেছে নিলেও সমস্যা না হয়
  insert into accounts(unique_id,name,gmail,whatsapp,team,details,password_hash)
  values (p_id, trim(p_name), lower(trim(p_gmail)), wa, r.team, p_details, p_hash);
  return json_build_object('ok',true,'roster',true,'match',true);
end $$;

-- ---------- 5. change_password (শিক্ষার্থী নিজে; পুরোনো hash auto-upgrade-এও ব্যবহৃত) ----------
create or replace function change_password(p_id text,p_gmail text,p_old_hash text,p_new_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype; k text; mins int;
begin
  k := 'student:' || lower(coalesce(p_id,'')) || ':' || lower(trim(coalesce(p_gmail,'')));
  mins := login_lock_minutes(k);
  if mins > 0 then
    return json_build_object('ok',false,'msg','অনেকবার ভুল চেষ্টা হয়েছে। ' || mins || ' মিনিট পর আবার চেষ্টা করুন।');
  end if;
  if coalesce(p_new_hash,'') not like 'pbkdf2$%' or length(p_new_hash) < 32 then
    return json_build_object('ok',false,'msg','নতুন password ঠিকমতো তৈরি হয়নি। আবার চেষ্টা করুন।');
  end if;
  select * into a from accounts
   where unique_id = p_id and lower(gmail) = lower(trim(p_gmail)) and password_hash = p_old_hash;
  if a.unique_id is null then
    perform record_login_failure(k);
    return json_build_object('ok',false,'msg','বর্তমান password মেলেনি।');
  end if;
  if a.status in ('terminated','rejected') then
    return json_build_object('ok',false,'msg','এই account বন্ধ আছে। Admin-এর সাথে যোগাযোগ করুন।');
  end if;
  update accounts set password_hash = p_new_hash where unique_id = p_id;
  perform clear_login_failures(k);
  return json_build_object('ok',true);
end $$;
grant execute on function change_password(text,text,text,text) to anon, authenticated;

-- ---------- 6. submit_work: proof link শুধু http/https ----------
create or replace function submit_work(p_id text,p_gmail text,p_hash text,p_assignment bigint,p_status text,p_reason text,p_proof text)
returns json language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype;
begin
  select * into a from accounts
   where unique_id = p_id and lower(gmail) = lower(trim(p_gmail))
     and password_hash = p_hash and status = 'approved';
  if a.unique_id is null then return json_build_object('ok',false,'msg','Login ঠিক নেই।'); end if;
  if p_status not in ('Yes','No') then
    return json_build_object('ok',false,'msg','অবস্থা Yes বা No হতে হবে।');
  end if;
  if p_status = 'No' and coalesce(trim(p_reason),'') = '' then
    return json_build_object('ok',false,'msg','No দিলে কারণ লিখতেই হবে।');
  end if;
  if coalesce(trim(p_proof),'') <> '' and trim(p_proof) !~* '^https?://[^\s]+$' then
    return json_build_object('ok',false,'msg','Proof link অবশ্যই http:// বা https:// দিয়ে শুরু হতে হবে।');
  end if;
  if not exists (select 1 from assignments where id = p_assignment and team = a.team) then
    return json_build_object('ok',false,'msg','এই কাজ আপনার team-এর নয়।');
  end if;
  insert into submissions values (p_assignment,p_id,p_status,p_reason,nullif(trim(p_proof),''))
  on conflict (assignment_id,unique_id) do update
    set student_status = excluded.student_status, reason = excluded.reason,
        proof = excluded.proof, created_at = now();
  return json_build_object('ok',true);
end $$;

-- ---------- 7. student_bundle: lockout + attendance session ----------
create or replace function student_bundle(p_id text,p_gmail text,p_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype; k text; mins int;
begin
  k := 'student:' || lower(coalesce(p_id,'')) || ':' || lower(trim(coalesce(p_gmail,'')));
  mins := login_lock_minutes(k);
  if mins > 0 then
    return json_build_object('ok',false,'msg','অনেকবার ভুল password দেওয়া হয়েছে। ' || mins || ' মিনিট পর আবার চেষ্টা করুন।');
  end if;
  select * into a from accounts
   where unique_id = p_id and lower(gmail) = lower(trim(p_gmail)) and password_hash = p_hash;
  if a.unique_id is null then
    perform record_login_failure(k);
    return json_build_object('ok',false,'msg','ID, Gmail বা password মেলেনি।');
  end if;
  perform clear_login_failures(k);
  if a.status <> 'approved' then
    return json_build_object('ok',false,'msg',case a.status
      when 'pending' then 'আপনার account Admin-এর approval-এর অপেক্ষায় আছে।'
      when 'suspended' then 'আপনার account সাময়িকভাবে বন্ধ (suspended) আছে। Admin-এর সাথে যোগাযোগ করুন।'
      when 'terminated' then 'আপনার account স্থায়ীভাবে বন্ধ (terminated) করা হয়েছে।'
      else 'আপনার account approve হয়নি।' end);
  end if;
  return json_build_object('ok',true,
    'me',json_build_object('id',a.unique_id,'name',a.name,'team',a.team),
    'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json)
                       from announcements x where x.team = 'সবাই' or x.team = a.team),
    'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,
                        'title',s.title,'deadline',s.deadline,'note',s.note,
                        'my',(select row_to_json(m) from (select student_status as status,reason,proof
                                from submissions where assignment_id = s.id and unique_id = a.unique_id) m))
                        order by s.id),'[]'::json)
                     from assignments s where s.team = a.team),
    'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'session',session,'present',present)
                        order by class_date desc, session),'[]'::json)
                    from attendance where unique_id = a.unique_id),
    'microstock',(select coalesce(json_agg(row_to_json(m) order by m.label),'[]'::json)
                    from microstock_accounts m where m.unique_id = a.unique_id),
    'history',(select coalesce(json_agg(json_build_object('assignment_id',assignment_id,'status',student_status)),'[]'::json)
                 from submissions where unique_id = a.unique_id));
end $$;

-- ---------- 8. admin_bundle: lockout বার্তা + attendance session ----------
create or replace function admin_bundle(p_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare mins int;
begin
  mins := login_lock_minutes('admin');
  if mins > 0 then
    return json_build_object('ok',false,'msg','অনেকবার ভুল Admin password দেওয়া হয়েছে। ' || mins || ' মিনিট পর আবার চেষ্টা করুন।');
  end if;
  if not admin_check(p_hash) then
    return json_build_object('ok',false,'msg','ভুল password।');
  end if;
  return json_build_object('ok',true,
    'teams',(select coalesce(json_agg(id order by id),'[]'::json) from teams),
    'accounts',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,
                    'whatsapp',whatsapp,'team',team,'details',details,'status',status,
                    'rosterMatch',exists(select 1 from roster r where r.unique_id = accounts.unique_id
                        and lower(coalesce(r.gmail,'')) = lower(accounts.gmail)))
                    order by unique_id),'[]'::json) from accounts),
    'roster',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'team',team)
                    order by unique_id),'[]'::json) from roster),
    'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json) from announcements x),
    'microstock',(select coalesce(json_agg(row_to_json(m) order by m.unique_id,m.label),'[]'::json) from microstock_accounts m),
    'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,
                        'deadline',s.deadline,'note',s.note,
                        'submissions',(select coalesce(json_agg(json_build_object('id',unique_id,'status',student_status,
                                            'reason',reason,'proof',proof)),'[]'::json)
                                         from submissions where assignment_id = s.id))
                        order by s.id),'[]'::json) from assignments s),
    'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'session',session,'team',team,
                        'id',unique_id,'present',present)),'[]'::json) from attendance));
end $$;

-- ---------- 9. admin_action: সব পুরোনো action + password বদল/reset + validation ----------
create or replace function admin_action(p_hash text,p_action text,p_payload jsonb)
returns json language plpgsql security definer set search_path = public as $$
declare pid text; mins int; sess text;
begin
  mins := login_lock_minutes('admin');
  if mins > 0 then
    return json_build_object('ok',false,'msg','অনেকবার ভুল Admin password দেওয়া হয়েছে। ' || mins || ' মিনিট পর আবার চেষ্টা করুন।');
  end if;
  if not admin_check(p_hash) then
    return json_build_object('ok',false,'msg','ভুল password।');
  end if;

  if p_action = 'change_admin_password' then
    if coalesce(p_payload->>'new_hash','') not like 'pbkdf2$%' or length(p_payload->>'new_hash') < 32 then
      return json_build_object('ok',false,'msg','নতুন Admin password ঠিকমতো তৈরি হয়নি। আবার চেষ্টা করুন।');
    end if;
    insert into settings(k,v) values ('admin_hash', p_payload->>'new_hash')
    on conflict (k) do update set v = excluded.v;
    perform clear_login_failures('admin');

  elsif p_action = 'reset_password' then
    if coalesce(p_payload->>'new_hash','') not like 'pbkdf2$%' or length(p_payload->>'new_hash') < 32 then
      return json_build_object('ok',false,'msg','নতুন password ঠিকমতো তৈরি হয়নি। আবার চেষ্টা করুন।');
    end if;
    update accounts set password_hash = p_payload->>'new_hash'
     where unique_id = p_payload->>'id';
    if not found then
      return json_build_object('ok',false,'msg','এই ID-র account পাওয়া যায়নি।');
    end if;

  elsif p_action = 'add_team' then
    if coalesce(trim(p_payload->>'team'),'') = '' then
      return json_build_object('ok',false,'msg','Team-এর নাম লিখুন।');
    end if;
    insert into teams values (trim(p_payload->>'team')) on conflict do nothing;

  elsif p_action = 'add_student' then
    if coalesce(p_payload->>'id','') !~ '^[A-Za-z0-9_-]{2,32}$' then
      return json_build_object('ok',false,'msg','Unique ID ঠিক নয় (শুধু ইংরেজি অক্ষর, সংখ্যা, - ও _ চলবে)।');
    end if;
    if lower(coalesce(p_payload->>'gmail','')) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      return json_build_object('ok',false,'msg','সঠিক Gmail লিখুন।');
    end if;
    if coalesce(trim(p_payload->>'team'),'') = '' then
      return json_build_object('ok',false,'msg','Team বেছে নিন।');
    end if;
    insert into teams values (trim(p_payload->>'team')) on conflict do nothing;
    insert into roster values (p_payload->>'id', p_payload->>'name',
        lower(trim(p_payload->>'gmail')), trim(p_payload->>'team'))
    on conflict (unique_id) do update
      set name = excluded.name, gmail = excluded.gmail, team = excluded.team;
    if coalesce(p_payload->>'hash','') <> '' then
      insert into accounts(unique_id,name,gmail,whatsapp,team,details,password_hash,status)
      values (p_payload->>'id', p_payload->>'name', lower(trim(p_payload->>'gmail')),
              p_payload->>'whatsapp', trim(p_payload->>'team'), p_payload->>'details',
              p_payload->>'hash', coalesce(nullif(p_payload->>'status',''),'approved'))
      on conflict (unique_id) do update
        set name = excluded.name, gmail = excluded.gmail, whatsapp = excluded.whatsapp,
            team = excluded.team, details = excluded.details, status = excluded.status,
            password_hash = excluded.password_hash;
    end if;

  elsif p_action = 'decide' then
    if coalesce(p_payload->>'status','') not in ('approved','rejected','pending') then
      return json_build_object('ok',false,'msg','অবস্থা ঠিক নয়।');
    end if;
    update accounts set status = p_payload->>'status' where unique_id = p_payload->>'id';

  elsif p_action = 'edit' then
    if coalesce(p_payload->>'gmail','') <> ''
       and lower(p_payload->>'gmail') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      return json_build_object('ok',false,'msg','সঠিক Gmail লিখুন।');
    end if;
    if coalesce(p_payload->>'team','') <> ''
       and not exists (select 1 from teams where id = p_payload->>'team') then
      return json_build_object('ok',false,'msg','এই Team নেই। আগে Team যোগ করুন।');
    end if;
    update accounts set name = coalesce(nullif(p_payload->>'name',''),name),
        gmail = lower(coalesce(nullif(p_payload->>'gmail',''),gmail)),
        whatsapp = p_payload->>'whatsapp', team = p_payload->>'team',
        details = p_payload->>'details'
     where unique_id = p_payload->>'id';
    update roster set name = coalesce(nullif(p_payload->>'name',''),name),
        gmail = lower(coalesce(nullif(p_payload->>'gmail',''),gmail)),
        team = p_payload->>'team'
     where unique_id = p_payload->>'id';

  elsif p_action = 'suspend' then
    update accounts set status = 'suspended'
     where unique_id = p_payload->>'id' and status = 'approved';
  elsif p_action = 'reactivate' then
    update accounts set status = 'approved'
     where unique_id = p_payload->>'id' and status = 'suspended';
  elsif p_action = 'terminate' then
    update accounts set status = 'terminated' where unique_id = p_payload->>'id';

  elsif p_action = 'microstock_edit' then
    if coalesce((p_payload->>'total_files')::int,0) < 0
       or coalesce((p_payload->>'approved_files')::int,0) < 0
       or coalesce((p_payload->>'earning_usd')::numeric,0) < 0
       or coalesce((p_payload->>'target_files')::int,100) <= 0 then
      return json_build_object('ok',false,'msg','সংখ্যা ঋণাত্মক হতে পারবে না, Target ০-এর বেশি হতে হবে।');
    end if;
    if coalesce((p_payload->>'approved_files')::int,0) > coalesce((p_payload->>'total_files')::int,0) then
      return json_build_object('ok',false,'msg','Approved File মোট File-এর বেশি হতে পারবে না।');
    end if;
    insert into microstock_accounts(unique_id,platform,label,account_name,account_email,
        total_files,approved_files,earning_usd,target_files,updated_at)
    values (p_payload->>'id', coalesce(nullif(p_payload->>'platform',''),'Adobe Stock'),
        p_payload->>'label', p_payload->>'account_name', p_payload->>'account_email',
        coalesce((p_payload->>'total_files')::int,0), coalesce((p_payload->>'approved_files')::int,0),
        coalesce((p_payload->>'earning_usd')::numeric,0), coalesce((p_payload->>'target_files')::int,100), now())
    on conflict (unique_id,label) do update
      set platform = excluded.platform, account_name = excluded.account_name,
          account_email = excluded.account_email, total_files = excluded.total_files,
          approved_files = excluded.approved_files, earning_usd = excluded.earning_usd,
          target_files = excluded.target_files, updated_at = now();

  elsif p_action = 'announce' then
    if coalesce(trim(p_payload->>'title'),'') = '' or coalesce(trim(p_payload->>'body'),'') = '' then
      return json_build_object('ok',false,'msg','নোটিশের শিরোনাম ও লেখা দুটোই লিখুন।');
    end if;
    if coalesce(p_payload->>'team','সবাই') <> 'সবাই'
       and not exists (select 1 from teams where id = p_payload->>'team') then
      return json_build_object('ok',false,'msg','এই Team নেই।');
    end if;
    insert into announcements(team,title,body)
    values (coalesce(nullif(p_payload->>'team',''),'সবাই'), p_payload->>'title', p_payload->>'body');

  elsif p_action = 'assignment' then
    if coalesce(p_payload->>'type','') not in ('HW','Classwork') then
      return json_build_object('ok',false,'msg','ধরন HW বা Classwork হতে হবে।');
    end if;
    if coalesce(trim(p_payload->>'title'),'') = '' then
      return json_build_object('ok',false,'msg','শিরোনাম লিখুন।');
    end if;
    if not exists (select 1 from teams where id = p_payload->>'team') then
      return json_build_object('ok',false,'msg','এই Team নেই।');
    end if;
    insert into assignments(team,type,title,deadline)
    values (p_payload->>'team', p_payload->>'type', p_payload->>'title',
            nullif(p_payload->>'deadline','')::date);

  elsif p_action = 'attendance' then
    sess := coalesce(nullif(trim(p_payload->>'session'),''), 'Class');
    for pid in select jsonb_array_elements_text(p_payload->'ids') loop
      insert into attendance(class_date,team,unique_id,present,session)
      values ((p_payload->>'date')::date, p_payload->>'team', pid,
              (p_payload->'present') ? pid, sess)
      on conflict (class_date,session,unique_id) do update
        set present = excluded.present, team = excluded.team;
    end loop;

  else
    return json_build_object('ok',false,'msg','unknown action');
  end if;
  return json_build_object('ok',true);
end $$;

-- ---------- 10. seed_once পুরোপুরি বন্ধ ----------
-- drop করলেই grant-ও মুছে যায়; function না থাকলেও error হবে না
drop function if exists seed_once(jsonb,jsonb,jsonb);

-- ---------- 11. Grants (আগের মতোই, শুধু দরকারি RPC public) ----------
revoke all on all tables in schema public from anon, authenticated;
grant execute on function
  public_announcements(),
  public_teams(),
  register_student(text,text,text,text,text,text,text),
  student_bundle(text,text,text),
  submit_work(text,text,text,bigint,text,text,text),
  save_microstock(text,text,text,text,text,text,text,int,int,numeric),
  change_password(text,text,text,text),
  admin_bundle(text),
  admin_action(text,text,jsonb)
to anon, authenticated;
revoke execute on function admin_check(text) from public, anon, authenticated;
revoke execute on function login_lock_minutes(text) from public, anon, authenticated;
revoke execute on function record_login_failure(text) from public, anon, authenticated;
revoke execute on function clear_login_failures(text) from public, anon, authenticated;
