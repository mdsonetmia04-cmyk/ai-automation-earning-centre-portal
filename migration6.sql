-- ============================================================
-- AI Automation & Earning Centre Portal — migration6.sql
-- কাজ: Google দিয়ে Login (Supabase Auth Google provider)
-- নিয়ম: Google দিয়ে এলেও Admin approve না করা পর্যন্ত access নেই।
--        নতুন Google user = pending registration (নাম, Gmail, ছবি
--        Admin দেখতে পাবেন)। আগে থেকে approved account-এর Gmail
--        মিললে সরাসরি login হবে।
-- চালানোর নিয়ম: Supabase Dashboard -> SQL Editor -> পুরোটা paste -> Run
-- migration5.sql আগে চলা থাকতে হবে। একাধিকবার চালালেও ক্ষতি নেই।
-- ============================================================

alter table accounts add column if not exists google_id text;
alter table accounts add column if not exists photo_url text;
alter table accounts add column if not exists auth_provider text not null default 'password';
alter table accounts alter column password_hash drop not null;
create unique index if not exists accounts_google_id_key
  on accounts(google_id) where google_id is not null;

-- ---------- JWT থেকে Google পরিচয় (client-এর পাঠানো তথ্য বিশ্বাস নয়) ----------
create or replace function google_claims() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c jsonb;
begin
  begin
    c := nullif(current_setting('request.jwt.claims', true), '')::jsonb;
  exception when others then
    c := null;
  end;
  return coalesce(c, '{}'::jsonb);
end $$;
revoke execute on function google_claims() from public, anon, authenticated;

-- ---------- approved শিক্ষার্থীর bundle (password/Google দুই পথেই এক) ----------
create or replace function build_student_bundle(p_unique_id text) returns json
language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype;
begin
  select * into a from accounts where unique_id = p_unique_id;
  if a.unique_id is null or a.status <> 'approved' then
    return json_build_object('ok',false,'msg','Login ঠিক নেই।');
  end if;
  return json_build_object('ok',true,
    'me',json_build_object('id',a.unique_id,'name',a.name,'team',a.team,
                          'photo',a.photo_url,'provider',a.auth_provider),
    'announcements',(select coalesce(json_agg(row_to_json(x) order by x.pinned desc, x.created_at desc),'[]'::json)
                       from announcements x where x.team = 'সবাই' or x.team = a.team),
    'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,
                        'title',s.title,'deadline',s.deadline,'note',s.note,
                        'my',(select row_to_json(m) from (select student_status as status,reason,proof,marks,feedback
                                from submissions where assignment_id = s.id and unique_id = a.unique_id) m))
                        order by s.id),'[]'::json)
                     from assignments s where s.team = a.team),
    'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'session',session,'present',present)
                        order by class_date desc, session),'[]'::json)
                    from attendance where unique_id = a.unique_id),
    'microstock',(select coalesce(json_agg(row_to_json(m) order by m.label),'[]'::json)
                    from microstock_accounts m where m.unique_id = a.unique_id),
    'class_info',json_build_object(
      'class_schedule',(select v from settings where k='class_schedule'),
      'meet_link',(select v from settings where k='meet_link')),
    'resources',(select coalesce(json_agg(row_to_json(r) order by r.created_at desc),'[]'::json)
                   from resources r where r.team='সবাই' or r.team=a.team),
    'history',(select coalesce(json_agg(json_build_object('assignment_id',assignment_id,'status',student_status)),'[]'::json)
                 from submissions where unique_id = a.unique_id));
end $$;
revoke execute on function build_student_bundle(text) from public, anon, authenticated;

-- student_bundle আগের আচরণই রাখে, শুধু bundle builder ব্যবহার করে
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
   where unique_id = p_id and lower(gmail) = lower(trim(p_gmail))
     and password_hash is not null and password_hash = p_hash;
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
  return build_student_bundle(a.unique_id);
end $$;

-- ---------- Google account খোঁজা/তৈরি (pending) ----------
create or replace function google_account() returns accounts
language plpgsql security definer set search_path = public as $$
declare
  c jsonb := google_claims();
  meta jsonb := coalesce(c->'user_metadata', '{}'::jsonb);
  v_email text := lower(trim(coalesce(c->>'email','')));
  v_sub text := nullif(trim(coalesce(c->>'sub','')),'');
  v_name text := nullif(trim(coalesce(meta->>'full_name', meta->>'name','')),'');
  v_photo text := nullif(trim(coalesce(meta->>'avatar_url', meta->>'picture','')),'');
  a accounts%rowtype; r roster%rowtype; new_id text;
begin
  if v_email = '' or v_sub is null then
    return null;
  end if;
  -- Google provider ছাড়া অন্য login দিয়ে এই পথে ঢোকা যাবে না
  if coalesce(c->'app_metadata'->>'provider','') <> 'google' then
    return null;
  end if;

  select * into a from accounts
   where google_id = v_sub or lower(gmail) = v_email
   order by (google_id = v_sub) desc limit 1;

  if a.unique_id is not null then
    update accounts set
      google_id = v_sub,
      photo_url = coalesce(v_photo, photo_url),
      auth_provider = case when password_hash is null then 'google' else 'google+password' end
     where unique_id = a.unique_id
     returning * into a;
    return a;
  end if;

  -- নতুন: roster-এ Gmail থাকলে সেই ID/team, না থাকলে অস্থায়ী Google ID
  select * into r from roster where lower(coalesce(gmail,'')) = v_email limit 1;
  if r.unique_id is not null and not exists (select 1 from accounts where unique_id = r.unique_id) then
    new_id := r.unique_id;
  else
    new_id := 'G-' || upper(substr(md5(v_sub), 1, 10));
  end if;

  insert into accounts(unique_id,name,gmail,whatsapp,team,details,password_hash,
                       status,google_id,photo_url,auth_provider)
  values (new_id,
          coalesce(v_name, r.name, split_part(v_email,'@',1)),
          v_email, null, r.team,
          'Google দিয়ে register করেছেন। Admin যাচাই করে approve করবেন।',
          null, 'pending', v_sub, v_photo, 'google')
  on conflict (unique_id) do nothing
  returning * into a;

  if a.unique_id is null then
    select * into a from accounts where google_id = v_sub or lower(gmail) = v_email limit 1;
  end if;
  return a;
end $$;
revoke execute on function google_account() from public, anon, authenticated;

-- ---------- Google login: approved হলে bundle, না হলে pending বার্তা ----------
create or replace function google_login() returns json
language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype;
begin
  a := google_account();
  if a.unique_id is null then
    return json_build_object('ok',false,'msg','Google login যাচাই করা যায়নি। আবার চেষ্টা করুন।');
  end if;
  if a.status <> 'approved' then
    return json_build_object('ok',false,'pending',a.status='pending',
      'me',json_build_object('id',a.unique_id,'name',a.name,'gmail',a.gmail,
                             'team',a.team,'photo',a.photo_url,'status',a.status),
      'msg',case a.status
        when 'pending' then 'Google দিয়ে registration জমা হয়েছে। Admin approve করলেই login করতে পারবেন — approval-এর আগে access পাবেন না।'
        when 'suspended' then 'আপনার account সাময়িকভাবে বন্ধ (suspended) আছে। Admin-এর সাথে যোগাযোগ করুন।'
        when 'terminated' then 'আপনার account স্থায়ীভাবে বন্ধ (terminated) করা হয়েছে।'
        else 'আপনার account approve হয়নি।' end);
  end if;
  return (build_student_bundle(a.unique_id)::jsonb
         || jsonb_build_object('gmail', a.gmail))::json;
end $$;
grant execute on function google_login() to authenticated;

create or replace function google_student_bundle() returns json
language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype;
begin
  a := google_account();
  if a.unique_id is null then
    return json_build_object('ok',false,'msg','Google login যাচাই করা যায়নি।');
  end if;
  if a.status <> 'approved' then
    return json_build_object('ok',false,'pending',a.status='pending',
      'msg','আপনার account Admin-এর approval-এর অপেক্ষায় আছে।');
  end if;
  return (build_student_bundle(a.unique_id)::jsonb
         || jsonb_build_object('gmail', a.gmail))::json;
end $$;
grant execute on function google_student_bundle() to authenticated;

-- ---------- Google login অবস্থায় HW জমা / Microstock save ----------
create or replace function google_submit_work(p_assignment bigint,p_status text,p_reason text,p_proof text)
returns json language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype;
begin
  a := google_account();
  if a.unique_id is null or a.status <> 'approved' then
    return json_build_object('ok',false,'msg','Login ঠিক নেই বা account approve হয়নি।');
  end if;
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
  if exists (select 1 from assignments where id = p_assignment and deadline is not null
             and deadline < (now() at time zone 'Asia/Dhaka')::date) then
    return json_build_object('ok',false,'msg','Deadline শেষ — এখন আর জমা দেওয়া যাবে না।');
  end if;
  insert into submissions values (p_assignment,a.unique_id,p_status,p_reason,nullif(trim(p_proof),''))
  on conflict (assignment_id,unique_id) do update
    set student_status = excluded.student_status, reason = excluded.reason,
        proof = excluded.proof, created_at = now();
  return json_build_object('ok',true);
end $$;
grant execute on function google_submit_work(bigint,text,text,text) to authenticated;

create or replace function google_save_microstock(p_label text,p_platform text,p_account_name text,
  p_account_email text,p_total int,p_approved int,p_earning numeric)
returns json language plpgsql security definer set search_path = public as $$
declare a accounts%rowtype;
begin
  a := google_account();
  if a.unique_id is null or a.status <> 'approved' then
    return json_build_object('ok',false,'msg','Login ঠিক নেই বা account approve হয়নি।');
  end if;
  insert into microstock_accounts(unique_id,platform,label,account_name,account_email,
                                 total_files,approved_files,earning_usd,updated_at)
  values(a.unique_id,coalesce(nullif(p_platform,''),'Adobe Stock'),p_label,p_account_name,
         p_account_email,greatest(coalesce(p_total,0),0),greatest(coalesce(p_approved,0),0),
         greatest(coalesce(p_earning,0),0),now())
  on conflict(unique_id,label) do update set platform=excluded.platform,
    account_name=excluded.account_name,account_email=excluded.account_email,
    total_files=excluded.total_files,approved_files=excluded.approved_files,
    earning_usd=excluded.earning_usd,updated_at=now();
  return json_build_object('ok',true);
end $$;
grant execute on function google_save_microstock(text,text,text,text,int,int,numeric) to authenticated;

-- ---------- Admin: Google basic info (ছবি, provider) দেখতে পাবেন ----------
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
                    'photo',photo_url,'provider',auth_provider,
                    'rosterMatch',exists(select 1 from roster r where r.unique_id = accounts.unique_id
                        and lower(coalesce(r.gmail,'')) = lower(accounts.gmail)))
                    order by unique_id),'[]'::json) from accounts),
    'roster',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'team',team)
                    order by unique_id),'[]'::json) from roster),
    'announcements',(select coalesce(json_agg(row_to_json(x) order by x.pinned desc, x.created_at desc),'[]'::json) from announcements x),
    'microstock',(select coalesce(json_agg(row_to_json(m) order by m.unique_id,m.label),'[]'::json) from microstock_accounts m),
    'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,
                        'deadline',s.deadline,'note',s.note,
                        'submissions',(select coalesce(json_agg(json_build_object('id',unique_id,'status',student_status,
                                            'reason',reason,'proof',proof,'marks',marks,'feedback',feedback)),'[]'::json)
                                         from submissions where assignment_id = s.id))
                        order by s.id),'[]'::json) from assignments s),
    'class_info',json_build_object(
      'class_schedule',(select v from settings where k='class_schedule'),
      'meet_link',(select v from settings where k='meet_link')),
    'resources',(select coalesce(json_agg(row_to_json(r) order by r.created_at desc),'[]'::json) from resources r),
    'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'session',session,'team',team,
                        'id',unique_id,'present',present)),'[]'::json) from attendance));
end $$;
