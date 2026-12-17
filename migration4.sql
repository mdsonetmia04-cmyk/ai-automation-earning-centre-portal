-- ============================================================
-- AI Automation & Earning Centre Portal — migration4.sql
-- তারিখ: 2026-12-18
-- কাজ: notice pin/edit/delete, class schedule + fixed Meet link,
--      recordings/slides resources, HW marks/feedback, deadline lock
-- চালানোর নিয়ম: Supabase Dashboard -> SQL Editor -> পুরোটা paste -> Run
-- migration3.sql আগে চলা থাকতে হবে। একাধিকবার চালালেও ক্ষতি নেই।
-- ============================================================

alter table announcements add column if not exists pinned boolean not null default false;
alter table submissions add column if not exists marks int;
alter table submissions add column if not exists feedback text;
create table if not exists resources(
  id bigint generated always as identity primary key,
  team text default 'সবাই', kind text default 'Resource',
  title text not null, url text not null,
  created_at timestamptz default now());
revoke all on resources from anon, authenticated;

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
  if exists (select 1 from assignments where id = p_assignment and deadline is not null
             and deadline < (now() at time zone 'Asia/Dhaka')::date) then
    return json_build_object('ok',false,'msg','Deadline শেষ — এখন আর জমা দেওয়া যাবে না।');
  end if;
  insert into submissions values (p_assignment,p_id,p_status,p_reason,nullif(trim(p_proof),''))
  on conflict (assignment_id,unique_id) do update
    set student_status = excluded.student_status, reason = excluded.reason,
        proof = excluded.proof, created_at = now();
  return json_build_object('ok',true);
end $$;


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

  elsif p_action = 'announce_edit' then
    if coalesce(trim(p_payload->>'title'),'') = '' or coalesce(trim(p_payload->>'body'),'') = '' then
      return json_build_object('ok',false,'msg','নোটিশের শিরোনাম ও লেখা দুটোই লিখুন।');
    end if;
    update announcements set team=coalesce(nullif(p_payload->>'team',''),'সবাই'),
      title=p_payload->>'title', body=p_payload->>'body'
     where id=(p_payload->>'id')::bigint;
    if not found then return json_build_object('ok',false,'msg','নোটিশ পাওয়া যায়নি।'); end if;
  elsif p_action = 'announce_delete' then
    delete from announcements where id=(p_payload->>'id')::bigint;
  elsif p_action = 'announce_pin' then
    update announcements set pinned=coalesce((p_payload->>'pinned')::boolean,false)
     where id=(p_payload->>'id')::bigint;
  elsif p_action = 'set_class_info' then
    if coalesce(trim(p_payload->>'meet_link'),'') <> ''
       and trim(p_payload->>'meet_link') !~* '^https://[^\s]+$' then
      return json_build_object('ok',false,'msg','Meet link অবশ্যই https:// দিয়ে শুরু হতে হবে।');
    end if;
    insert into settings(k,v) values ('class_schedule',p_payload->>'class_schedule')
      on conflict (k) do update set v=excluded.v;
    insert into settings(k,v) values ('meet_link',nullif(trim(p_payload->>'meet_link'),''))
      on conflict (k) do update set v=excluded.v;
  elsif p_action = 'resource_add' then
    if coalesce(trim(p_payload->>'title'),'')='' or coalesce(trim(p_payload->>'url'),'') !~* '^https?://[^\s]+$' then
      return json_build_object('ok',false,'msg','শিরোনাম ও সঠিক https link দিন।');
    end if;
    insert into resources(team,kind,title,url) values (
      coalesce(nullif(p_payload->>'team',''),'সবাই'),
      coalesce(nullif(p_payload->>'kind',''),'Resource'),
      p_payload->>'title', trim(p_payload->>'url'));
  elsif p_action = 'resource_delete' then
    delete from resources where id=(p_payload->>'id')::bigint;
  elsif p_action = 'grade_submission' then
    if coalesce(nullif(p_payload->>'marks','')::int,0) < 0
       or coalesce(nullif(p_payload->>'marks','')::int,0) > 100 then
      return json_build_object('ok',false,'msg','Marks ০ থেকে ১০০-এর মধ্যে হতে হবে।');
    end if;
    update submissions set marks=nullif(p_payload->>'marks','')::int,
      feedback=nullif(trim(p_payload->>'feedback'),'')
     where assignment_id=(p_payload->>'assignment_id')::bigint
       and unique_id=p_payload->>'id';
    if not found then return json_build_object('ok',false,'msg','জমা পাওয়া যায়নি।'); end if;

  else
    return json_build_object('ok',false,'msg','unknown action');
  end if;
  return json_build_object('ok',true);
end $$;


-- Grants আগের মতোই (শুধু RPC public)
revoke all on all tables in schema public from anon, authenticated;
grant execute on function
  public_announcements(), public_teams(),
  register_student(text,text,text,text,text,text,text),
  student_bundle(text,text,text),
  submit_work(text,text,text,bigint,text,text,text),
  save_microstock(text,text,text,text,text,text,text,int,int,numeric),
  change_password(text,text,text,text),
  admin_bundle(text), admin_action(text,text,jsonb)
to anon, authenticated;
