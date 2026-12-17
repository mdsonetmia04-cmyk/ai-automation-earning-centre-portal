-- AI Automation & Earning Centre Portal — full Supabase setup
-- Privacy: tables have RLS enabled and NO anon policies (direct table access denied).
-- All access goes through SECURITY DEFINER RPCs that verify password hash and return only own data for students.
create table if not exists teams(id text primary key);
insert into teams values ('Team 1'),('Team 2'),('Team 3'),('Team 4'),('Team 5'),('Team 6') on conflict do nothing;
create table if not exists roster(unique_id text primary key,name text not null,gmail text,team text references teams(id));
create table if not exists accounts(unique_id text primary key,name text not null,gmail text not null,whatsapp text,team text references teams(id),details text,password_hash text not null,status text check(status in('pending','approved','rejected')) default 'pending',created_at timestamptz default now());
create table if not exists announcements(id bigint generated always as identity primary key,team text default 'সবাই',title text not null,body text not null,created_at timestamptz default now());
create table if not exists assignments(id bigint generated always as identity primary key,team text references teams(id),type text check(type in('HW','Classwork')),title text not null,deadline date,note text,created_at timestamptz default now());
create table if not exists submissions(assignment_id bigint references assignments(id) on delete cascade,unique_id text,student_status text check(student_status in('Yes','No')),reason text,proof text,created_at timestamptz default now(),primary key(assignment_id,unique_id));
create table if not exists attendance(class_date date,team text,unique_id text,present boolean not null,primary key(class_date,unique_id));
create table if not exists settings(k text primary key,v text);
alter table teams enable row level security;
alter table roster enable row level security;
alter table accounts enable row level security;
alter table announcements enable row level security;
alter table assignments enable row level security;
alter table submissions enable row level security;
alter table attendance enable row level security;
alter table settings enable row level security;

create or replace function public_announcements() returns json language sql security definer set search_path=public as $$
 select coalesce(json_agg(row_to_json(a) order by a.created_at desc),'[]'::json) from announcements a where a.team='সবাই' $$;

create or replace function register_student(p_id text,p_name text,p_gmail text,p_whatsapp text,p_team text,p_details text,p_hash text) returns json language plpgsql security definer set search_path=public as $$
declare r roster%rowtype;
begin
 if exists(select 1 from accounts where unique_id=p_id) then return json_build_object('ok',false,'msg','এই ID দিয়ে account আগেই আছে।'); end if;
 insert into accounts(unique_id,name,gmail,whatsapp,team,details,password_hash) values(p_id,p_name,lower(p_gmail),p_whatsapp,p_team,p_details,p_hash);
 select * into r from roster where unique_id=p_id;
 return json_build_object('ok',true,'roster',r.unique_id is not null,'match',r.unique_id is not null and lower(coalesce(r.gmail,''))=lower(p_gmail));
end $$;

create or replace function student_bundle(p_id text,p_gmail text,p_hash text) returns json language plpgsql security definer set search_path=public as $$
declare a accounts%rowtype;
begin
 select * into a from accounts where unique_id=p_id and lower(gmail)=lower(p_gmail) and password_hash=p_hash;
 if a.unique_id is null then return json_build_object('ok',false,'msg','ID, Gmail বা password মেলেনি।'); end if;
 if a.status<>'approved' then return json_build_object('ok',false,'msg',case when a.status='pending' then 'আপনার account Admin-এর approval-এর অপেক্ষায় আছে।' else 'আপনার account approve হয়নি।' end); end if;
 return json_build_object('ok',true,
  'me',json_build_object('id',a.unique_id,'name',a.name,'team',a.team),
  'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json) from announcements x where x.team='সবাই' or x.team=a.team),
  'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,'deadline',s.deadline,'note',s.note,'my', (select row_to_json(m) from (select student_status as status,reason,proof from submissions where assignment_id=s.id and unique_id=a.unique_id) m)) order by s.id),'[]'::json) from assignments s where s.team=a.team),
  'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'present',present) order by class_date desc),'[]'::json) from attendance where unique_id=a.unique_id),
  'history',(select coalesce(json_agg(json_build_object('assignment_id',assignment_id,'status',student_status) ),'[]'::json) from submissions where unique_id=a.unique_id));
end $$;

create or replace function submit_work(p_id text,p_gmail text,p_hash text,p_assignment bigint,p_status text,p_reason text,p_proof text) returns json language plpgsql security definer set search_path=public as $$
declare a accounts%rowtype;
begin
 select * into a from accounts where unique_id=p_id and lower(gmail)=lower(p_gmail) and password_hash=p_hash and status='approved';
 if a.unique_id is null then return json_build_object('ok',false,'msg','Login ঠিক নেই।'); end if;
 if p_status='No' and coalesce(trim(p_reason),'')='' then return json_build_object('ok',false,'msg','No দিলে কারণ লিখতেই হবে।'); end if;
 if not exists(select 1 from assignments where id=p_assignment and team=a.team) then return json_build_object('ok',false,'msg','এই কাজ আপনার team-এর নয়।'); end if;
 insert into submissions values(p_assignment,p_id,p_status,p_reason,p_proof) on conflict(assignment_id,unique_id) do update set student_status=excluded.student_status,reason=excluded.reason,proof=excluded.proof,created_at=now();
 return json_build_object('ok',true);
end $$;

create or replace function admin_check(p_hash text) returns boolean language plpgsql security definer set search_path=public as $$
declare v text;
begin
 select settings.v into v from settings where k='admin_hash';
 if v is null then insert into settings values('admin_hash',p_hash); return true; end if;
 return v=p_hash;
end $$;

create or replace function admin_bundle(p_hash text) returns json language plpgsql security definer set search_path=public as $$
begin
 if not admin_check(p_hash) then return json_build_object('ok',false,'msg','ভুল password।'); end if;
 return json_build_object('ok',true,
  'accounts',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'whatsapp',whatsapp,'team',team,'details',details,'status',status,'rosterMatch',exists(select 1 from roster r where r.unique_id=accounts.unique_id and lower(coalesce(r.gmail,''))=lower(accounts.gmail))) order by unique_id),'[]'::json) from accounts),
  'roster',(select coalesce(json_agg(json_build_object('id',unique_id,'name',name,'gmail',gmail,'team',team) order by unique_id),'[]'::json) from roster),
  'announcements',(select coalesce(json_agg(row_to_json(x) order by x.created_at desc),'[]'::json) from announcements x),
  'assignments',(select coalesce(json_agg(json_build_object('id',s.id,'team',s.team,'type',s.type,'title',s.title,'deadline',s.deadline,'note',s.note,'submissions',(select coalesce(json_agg(json_build_object('id',unique_id,'status',student_status,'reason',reason,'proof',proof)),'[]'::json) from submissions where assignment_id=s.id)) order by s.id),'[]'::json) from assignments s),
  'attendance',(select coalesce(json_agg(json_build_object('date',class_date,'team',team,'id',unique_id,'present',present)),'[]'::json) from attendance));
end $$;

create or replace function admin_action(p_hash text,p_action text,p_payload jsonb) returns json language plpgsql security definer set search_path=public as $$
declare pid text;
begin
 if not admin_check(p_hash) then return json_build_object('ok',false,'msg','ভুল password।'); end if;
 if p_action='decide' then update accounts set status=p_payload->>'status' where unique_id=p_payload->>'id';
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

revoke all on all tables in schema public from anon, authenticated;
grant execute on function public_announcements(),register_student(text,text,text,text,text,text,text),student_bundle(text,text,text),submit_work(text,text,text,bigint,text,text,text),admin_bundle(text),admin_action(text,text,jsonb) to anon, authenticated;
-- admin_check is internal only
revoke execute on function admin_check(text) from public, anon, authenticated;


create or replace function seed_once(p_roster jsonb,p_assignments jsonb,p_submissions jsonb) returns json language plpgsql security definer set search_path=public as $$
begin
 if exists(select 1 from roster) then return json_build_object('ok',false,'msg','already seeded'); end if;
 insert into roster select x->>'id',x->>'name',x->>'gmail',x->>'team' from jsonb_array_elements(p_roster) x;
 insert into assignments(id,team,type,title,deadline,note) select (x->>'id')::bigint,x->>'team',x->>'type',x->>'title',nullif(x->>'deadline','')::date,x->>'note' from jsonb_array_elements(p_assignments) x;
 insert into submissions select (x->>'assignment_id')::bigint,x->>'unique_id',x->>'student_status',x->>'reason',null from jsonb_array_elements(p_submissions) x;
 insert into announcements(team,title,body) values('সবাই','স্বাগতম','AI Automation & Earning Centre Student Portal-এ স্বাগতম। নিজের Unique ID ও Gmail দিয়ে register করুন, Admin approve করলে login করতে পারবেন।');
 perform setval(pg_get_serial_sequence('assignments','id'), (select max(id) from assignments));
 return json_build_object('ok',true);
end $$;
grant execute on function seed_once(jsonb,jsonb,jsonb) to anon, authenticated;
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


-- P0 fix (2026-12-17): seed_once আর public নয়। উপরের grant থাকলেও এই লাইনগুলো
-- শেষে চলায় seed_once বন্ধ হয়ে যাবে। নতুন setup-এ seed দরকার হলে migration3.sql দেখুন।
-- drop করলেই grant-ও মুছে যায়; function না থাকলেও error হবে না
drop function if exists seed_once(jsonb,jsonb,jsonb);
