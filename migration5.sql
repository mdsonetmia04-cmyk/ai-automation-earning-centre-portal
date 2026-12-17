-- ============================================================
-- AI Automation & Earning Centre Portal — migration5.sql
-- তারিখ: 2026-12-18
-- কাজ: Admin student delete (terminate-এর পাশাপাশি)
--      delete_student action: account + submissions + attendance
--      + microstock পুরোপুরি মুছে যায়; roster তালিকা থাকে,
--      তাই শিক্ষার্থী পরে আবার register করতে পারবে।
-- চালানোর নিয়ম: Supabase Dashboard -> SQL Editor -> পুরোটা paste -> Run
-- migration4.sql আগে চলা থাকতে হবে। একাধিকবার চালালেও ক্ষতি নেই।
-- ============================================================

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

  elsif p_action = 'delete_student' then
    -- Account পুরোপুরি delete: account + submissions + attendance + microstock।
    -- Roster (সেন্টারের তালিকা) থাকে, তাই শিক্ষার্থী চাইলে আবার register করতে পারবে।
    if not exists (select 1 from accounts where unique_id = p_payload->>'id') then
      return json_build_object('ok',false,'msg','এই ID-র account পাওয়া যায়নি।');
    end if;
    delete from submissions where unique_id = p_payload->>'id';
    delete from attendance where unique_id = p_payload->>'id';
    delete from microstock_accounts where unique_id = p_payload->>'id';
    delete from login_attempts where attempt_key like 'student:' || lower(p_payload->>'id') || ':%';
    delete from accounts where unique_id = p_payload->>'id';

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
