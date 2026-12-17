-- Migration 2: admin edit / suspend / reactivate / terminate
do $$ declare c text; begin
 select conname into c from pg_constraint where conrelid='accounts'::regclass and contype='c' and pg_get_constraintdef(oid) like '%status%';
 if c is not null then execute 'alter table accounts drop constraint '||quote_ident(c); end if;
end $$;
alter table accounts add constraint accounts_status_check check(status in('pending','approved','rejected','suspended','terminated'));

create or replace function student_bundle(p_id text,p_gmail text,p_hash text) returns json language plpgsql security definer set search_path=public as $$
declare a accounts%rowtype;
begin
 select * into a from accounts where unique_id=p_id and lower(gmail)=lower(p_gmail) and password_hash=p_hash;
 if a.unique_id is null then return json_build_object('ok',false,'msg','ID, Gmail বা password মেলেনি।'); end if;
 if a.status<>'approved' then return json_build_object('ok',false,'msg',case a.status
   when 'pending' then 'আপনার account Admin-এর approval-এর অপেক্ষায় আছে।'
   when 'suspended' then 'আপনার account সাময়িকভাবে বন্ধ (suspended) আছে। Admin-এর সাথে যোগাযোগ করুন।'
   when 'terminated' then 'আপনার account স্থায়ীভাবে বন্ধ (terminated) করা হয়েছে।'
   else 'আপনার account approve হয়নি।' end); end if;
 return json_build_object('ok',true,
  'me',json_build_object('id',a.unique_id,'name',a.name,'team',a.team),
  'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json) from announcements x where x.team='সবাই' or x.team=a.team),
  'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,'deadline',s.deadline,'note',s.note,'my', (select row_to_json(m) from (select student_status as status,reason,proof from submissions where assignment_id=s.id and unique_id=a.unique_id) m)) order by s.id),'[]'::json) from assignments s where s.team=a.team),
  'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'present',present) order by class_date desc),'[]'::json) from attendance where unique_id=a.unique_id),
  'history',(select coalesce(json_agg(json_build_object('assignment_id',assignment_id,'status',student_status) ),'[]'::json) from submissions where unique_id=a.unique_id));
end $$;

create or replace function admin_action(p_hash text,p_action text,p_payload jsonb) returns json language plpgsql security definer set search_path=public as $$
declare pid text;
begin
 if not admin_check(p_hash) then return json_build_object('ok',false,'msg','ভুল password।'); end if;
 if p_action='decide' then update accounts set status=p_payload->>'status' where unique_id=p_payload->>'id';
 elsif p_action='edit' then
   update accounts set name=coalesce(nullif(p_payload->>'name',''),name),
     gmail=lower(coalesce(nullif(p_payload->>'gmail',''),gmail)),
     whatsapp=p_payload->>'whatsapp', team=p_payload->>'team', details=p_payload->>'details'
   where unique_id=p_payload->>'id';
   update roster set name=coalesce(nullif(p_payload->>'name',''),name),
     gmail=lower(coalesce(nullif(p_payload->>'gmail',''),gmail)), team=p_payload->>'team'
   where unique_id=p_payload->>'id';
 elsif p_action='suspend' then update accounts set status='suspended' where unique_id=p_payload->>'id' and status='approved';
 elsif p_action='reactivate' then update accounts set status='approved' where unique_id=p_payload->>'id' and status='suspended';
 elsif p_action='terminate' then update accounts set status='terminated' where unique_id=p_payload->>'id';
 elsif p_action='announce' then insert into announcements(team,title,body) values(p_payload->>'team',p_payload->>'title',p_payload->>'body');
 elsif p_action='assignment' then insert into assignments(team,type,title,deadline) values(p_payload->>'team',p_payload->>'type',p_payload->>'title',nullif(p_payload->>'deadline','')::date);
 elsif p_action='attendance' then
   for pid in select jsonb_array_elements_text(p_payload->'ids') loop
     insert into attendance values((p_payload->>'date')::date,p_payload->>'team',pid, (p_payload->'present') ? pid)
     on conflict(class_date,unique_id) do update set present=excluded.present,team=excluded.team;
   end loop;
 else return json_build_object('ok',false,'msg','unknown action'); end if;
 return json_build_object('ok',true);
end $$;

-- Fix seed_once identity insert
create or replace function seed_once(p_roster jsonb,p_assignments jsonb,p_submissions jsonb) returns json language plpgsql security definer set search_path=public as $$
begin
 if exists(select 1 from roster) then return json_build_object('ok',false,'msg','already seeded'); end if;
 insert into roster select x->>'id',x->>'name',x->>'gmail',x->>'team' from jsonb_array_elements(p_roster) x;
 insert into assignments(id,team,type,title,deadline,note) overriding system value select (x->>'id')::bigint,x->>'team',x->>'type',x->>'title',nullif(x->>'deadline','')::date,x->>'note' from jsonb_array_elements(p_assignments) x;
 insert into submissions select (x->>'assignment_id')::bigint,x->>'unique_id',x->>'student_status',x->>'reason',null from jsonb_array_elements(p_submissions) x;
 insert into announcements(team,title,body) values('সবাই','স্বাগতম','AI Automation & Earning Centre Student Portal-এ স্বাগতম। নিজের Unique ID ও Gmail দিয়ে register করুন, Admin approve করলে login করতে পারবেন।');
 perform setval(pg_get_serial_sequence('assignments','id'), (select max(id) from assignments));
 return json_build_object('ok',true);
end $$;

-- Microstock accounts per student
create table if not exists microstock_accounts(
 id bigint generated always as identity primary key,
 unique_id text not null, platform text not null default 'Adobe Stock',
 label text not null, account_name text, account_email text,
 total_files int not null default 0, approved_files int not null default 0,
 earning_usd numeric not null default 0, target_files int not null default 100,
 updated_at timestamptz default now(), unique(unique_id,label));
alter table microstock_accounts enable row level security;
revoke all on microstock_accounts from anon, authenticated;

create or replace function save_microstock(p_id text,p_gmail text,p_hash text,p_label text,p_platform text,p_account_name text,p_account_email text,p_total int,p_approved int,p_earning numeric) returns json language plpgsql security definer set search_path=public as $$
begin
 if not exists(select 1 from accounts where unique_id=p_id and lower(gmail)=lower(p_gmail) and password_hash=p_hash and status='approved') then
   return json_build_object('ok',false,'msg','Login ঠিক নেই।'); end if;
 insert into microstock_accounts(unique_id,platform,label,account_name,account_email,total_files,approved_files,earning_usd,updated_at)
 values(p_id,coalesce(nullif(p_platform,''),'Adobe Stock'),p_label,p_account_name,p_account_email,greatest(coalesce(p_total,0),0),greatest(coalesce(p_approved,0),0),greatest(coalesce(p_earning,0),0),now())
 on conflict(unique_id,label) do update set platform=excluded.platform,account_name=excluded.account_name,account_email=excluded.account_email,total_files=excluded.total_files,approved_files=excluded.approved_files,earning_usd=excluded.earning_usd,updated_at=now();
 return json_build_object('ok',true);
end $$;
grant execute on function save_microstock(text,text,text,text,text,text,text,int,int,numeric) to anon, authenticated;

-- student_bundle with own microstock only
create or replace function student_bundle(p_id text,p_gmail text,p_hash text) returns json language plpgsql security definer set search_path=public as $$
declare a accounts%rowtype;
begin
 select * into a from accounts where unique_id=p_id and lower(gmail)=lower(p_gmail) and password_hash=p_hash;
 if a.unique_id is null then return json_build_object('ok',false,'msg','ID, Gmail বা password মেলেনি।'); end if;
 if a.status<>'approved' then return json_build_object('ok',false,'msg',case a.status
   when 'pending' then 'আপনার account Admin-এর approval-এর অপেক্ষায় আছে।'
   when 'suspended' then 'আপনার account সাময়িকভাবে বন্ধ (suspended) আছে। Admin-এর সাথে যোগাযোগ করুন।'
   when 'terminated' then 'আপনার account স্থায়ীভাবে বন্ধ (terminated) করা হয়েছে।'
   else 'আপনার account approve হয়নি।' end); end if;
 return json_build_object('ok',true,
  'me',json_build_object('id',a.unique_id,'name',a.name,'team',a.team),
  'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json) from announcements x where x.team='সবাই' or x.team=a.team),
  'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,'deadline',s.deadline,'note',s.note,'my', (select row_to_json(m) from (select student_status as status,reason,proof from submissions where assignment_id=s.id and unique_id=a.unique_id) m)) order by s.id),'[]'::json) from assignments s where s.team=a.team),
  'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'present',present) order by class_date desc),'[]'::json) from attendance where unique_id=a.unique_id),
  'microstock',(select coalesce(json_agg(row_to_json(m) order by m.label),'[]'::json) from microstock_accounts m where m.unique_id=a.unique_id),
  'history',(select coalesce(json_agg(json_build_object('assignment_id',assignment_id,'status',student_status) ),'[]'::json) from submissions where unique_id=a.unique_id));
end $$;

-- admin_bundle with all microstock
create or replace function admin_bundle(p_hash text) returns json language plpgsql security definer set search_path=public as $$
begin
 if not admin_check(p_hash) then return json_build_object('ok',false,'msg','ভুল password।'); end if;
 return json_build_object('ok',true,
  'accounts',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'whatsapp',whatsapp,'team',team,'details',details,'status',status,'rosterMatch',exists(select 1 from roster r where r.unique_id=accounts.unique_id and lower(coalesce(r.gmail,''))=lower(accounts.gmail))) order by unique_id),'[]'::json) from accounts),
  'roster',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'team',team) order by unique_id),'[]'::json) from roster),
  'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json) from announcements x),
  'microstock',(select coalesce(json_agg(row_to_json(m) order by m.unique_id,m.label),'[]'::json) from microstock_accounts m),
  'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,'deadline',s.deadline,'note',s.note,'submissions',(select coalesce(json_agg(json_build_object('id',unique_id,'status',student_status,'reason',reason,'proof',proof)),'[]'::json) from submissions where assignment_id=s.id)) order by s.id),'[]'::json) from assignments s),
  'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'team',team,'id',unique_id,'present',present)),'[]'::json) from attendance));
end $$;

-- admin_action: add microstock edit + target
create or replace function admin_action(p_hash text,p_action text,p_payload jsonb) returns json language plpgsql security definer set search_path=public as $$
declare pid text;
begin
 if not admin_check(p_hash) then return json_build_object('ok',false,'msg','ভুল password।'); end if;
 if p_action='decide' then update accounts set status=p_payload->>'status' where unique_id=p_payload->>'id';
 elsif p_action='edit' then
   update accounts set name=coalesce(nullif(p_payload->>'name',''),name),gmail=lower(coalesce(nullif(p_payload->>'gmail',''),gmail)),whatsapp=p_payload->>'whatsapp',team=p_payload->>'team',details=p_payload->>'details' where unique_id=p_payload->>'id';
   update roster set name=coalesce(nullif(p_payload->>'name',''),name),gmail=lower(coalesce(nullif(p_payload->>'gmail',''),gmail)),team=p_payload->>'team' where unique_id=p_payload->>'id';
 elsif p_action='suspend' then update accounts set status='suspended' where unique_id=p_payload->>'id' and status='approved';
 elsif p_action='reactivate' then update accounts set status='approved' where unique_id=p_payload->>'id' and status='suspended';
 elsif p_action='terminate' then update accounts set status='terminated' where unique_id=p_payload->>'id';
 elsif p_action='microstock_edit' then
   insert into microstock_accounts(unique_id,platform,label,account_name,account_email,total_files,approved_files,earning_usd,target_files,updated_at)
   values(p_payload->>'id',coalesce(nullif(p_payload->>'platform',''),'Adobe Stock'),p_payload->>'label',p_payload->>'account_name',p_payload->>'account_email',coalesce((p_payload->>'total_files')::int,0),coalesce((p_payload->>'approved_files')::int,0),coalesce((p_payload->>'earning_usd')::numeric,0),coalesce((p_payload->>'target_files')::int,100),now())
   on conflict(unique_id,label) do update set platform=excluded.platform,account_name=excluded.account_name,account_email=excluded.account_email,total_files=excluded.total_files,approved_files=excluded.approved_files,earning_usd=excluded.earning_usd,target_files=excluded.target_files,updated_at=now();
 elsif p_action='announce' then insert into announcements(team,title,body) values(p_payload->>'team',p_payload->>'title',p_payload->>'body');
 elsif p_action='assignment' then insert into assignments(team,type,title,deadline) values(p_payload->>'team',p_payload->>'type',p_payload->>'title',nullif(p_payload->>'deadline','')::date);
 elsif p_action='attendance' then
   for pid in select jsonb_array_elements_text(p_payload->'ids') loop
     insert into attendance values((p_payload->>'date')::date,p_payload->>'team',pid,(p_payload->'present') ? pid)
     on conflict(class_date,unique_id) do update set present=excluded.present,team=excluded.team;
   end loop;
 else return json_build_object('ok',false,'msg','unknown action'); end if;
 return json_build_object('ok',true);
end $$;

-- Teams dynamic + admin add student/team
create or replace function public_teams() returns json language sql security definer set search_path=public as $$
 select coalesce(json_agg(id order by id),'[]'::json) from teams $$;
grant execute on function public_teams() to anon, authenticated;
-- admin_bundle include teams
create or replace function admin_bundle(p_hash text) returns json language plpgsql security definer set search_path=public as $$
begin
 if not admin_check(p_hash) then return json_build_object('ok',false,'msg','ভুল password।'); end if;
 return json_build_object('ok',true,
  'teams',(select coalesce(json_agg(id order by id),'[]'::json) from teams),
  'accounts',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'whatsapp',whatsapp,'team',team,'details',details,'status',status,'rosterMatch',exists(select 1 from roster r where r.unique_id=accounts.unique_id and lower(coalesce(r.gmail,''))=lower(accounts.gmail))) order by unique_id),'[]'::json) from accounts),
  'roster',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'team',team) order by unique_id),'[]'::json) from roster),
  'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json) from announcements x),
  'microstock',(select coalesce(json_agg(row_to_json(m) order by m.unique_id,m.label),'[]'::json) from microstock_accounts m),
  'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,'deadline',s.deadline,'note',s.note,'submissions',(select coalesce(json_agg(json_build_object('id',unique_id,'status',student_status,'reason',reason,'proof',proof)),'[]'::json) from submissions where assignment_id=s.id)) order by s.id),'[]'::json) from assignments s),
  'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'team',team,'id',unique_id,'present',present)),'[]'::json) from attendance));
end $$;
-- admin_action add_team / add_student (keep previous actions)
create or replace function admin_action(p_hash text,p_action text,p_payload jsonb) returns json language plpgsql security definer set search_path=public as $$
declare pid text;
begin
 if not admin_check(p_hash) then return json_build_object('ok',false,'msg','ভুল password।'); end if;
 if p_action='add_team' then insert into teams values(p_payload->>'team') on conflict do nothing;
 elsif p_action='add_student' then
   insert into teams values(p_payload->>'team') on conflict do nothing;
   insert into roster values(p_payload->>'id',p_payload->>'name',lower(p_payload->>'gmail'),p_payload->>'team')
     on conflict(unique_id) do update set name=excluded.name,gmail=excluded.gmail,team=excluded.team;
   if coalesce(p_payload->>'hash','')<>'' then
     insert into accounts(unique_id,name,gmail,whatsapp,team,details,password_hash,status)
     values(p_payload->>'id',p_payload->>'name',lower(p_payload->>'gmail'),p_payload->>'whatsapp',p_payload->>'team',p_payload->>'details',p_payload->>'hash',coalesce(nullif(p_payload->>'status',''),'approved'))
     on conflict(unique_id) do update set name=excluded.name,gmail=excluded.gmail,whatsapp=excluded.whatsapp,team=excluded.team,details=excluded.details,status=excluded.status;
   end if;
 elsif p_action='decide' then update accounts set status=p_payload->>'status' where unique_id=p_payload->>'id';
 elsif p_action='edit' then
   update accounts set name=coalesce(nullif(p_payload->>'name',''),name),gmail=lower(coalesce(nullif(p_payload->>'gmail',''),gmail)),whatsapp=p_payload->>'whatsapp',team=p_payload->>'team',details=p_payload->>'details' where unique_id=p_payload->>'id';
   update roster set name=coalesce(nullif(p_payload->>'name',''),name),gmail=lower(coalesce(nullif(p_payload->>'gmail',''),gmail)),team=p_payload->>'team' where unique_id=p_payload->>'id';
 elsif p_action='suspend' then update accounts set status='suspended' where unique_id=p_payload->>'id' and status='approved';
 elsif p_action='reactivate' then update accounts set status='approved' where unique_id=p_payload->>'id' and status='suspended';
 elsif p_action='terminate' then update accounts set status='terminated' where unique_id=p_payload->>'id';
 elsif p_action='microstock_edit' then
   insert into microstock_accounts(unique_id,platform,label,account_name,account_email,total_files,approved_files,earning_usd,target_files,updated_at)
   values(p_payload->>'id',coalesce(nullif(p_payload->>'platform',''),'Adobe Stock'),p_payload->>'label',p_payload->>'account_name',p_payload->>'account_email',coalesce((p_payload->>'total_files')::int,0),coalesce((p_payload->>'approved_files')::int,0),coalesce((p_payload->>'earning_usd')::numeric,0),coalesce((p_payload->>'target_files')::int,100),now())
   on conflict(unique_id,label) do update set platform=excluded.platform,account_name=excluded.account_name,account_email=excluded.account_email,total_files=excluded.total_files,approved_files=excluded.approved_files,earning_usd=excluded.earning_usd,target_files=excluded.target_files,updated_at=now();
 elsif p_action='announce' then insert into announcements(team,title,body) values(p_payload->>'team',p_payload->>'title',p_payload->>'body');
 elsif p_action='assignment' then insert into assignments(team,type,title,deadline) values(p_payload->>'team',p_payload->>'type',p_payload->>'title',nullif(p_payload->>'deadline','')::date);
 elsif p_action='attendance' then
   for pid in select jsonb_array_elements_text(p_payload->'ids') loop
     insert into attendance values((p_payload->>'date')::date,p_payload->>'team',pid,(p_payload->'present') ? pid)
     on conflict(class_date,unique_id) do update set present=excluded.present,team=excluded.team;
   end loop;
 else return json_build_object('ok',false,'msg','unknown action'); end if;
 return json_build_object('ok',true);
end $$;


-- P0 fix (2026-12-17): seed_once আর public নয়। উপরের grant থাকলেও এই লাইনগুলো
-- শেষে চলায় seed_once বন্ধ হয়ে যাবে। নতুন setup-এ seed দরকার হলে migration3.sql দেখুন।
-- drop করলেই grant-ও মুছে যায়; function না থাকলেও error হবে না
drop function if exists seed_once(jsonb,jsonb,jsonb);
