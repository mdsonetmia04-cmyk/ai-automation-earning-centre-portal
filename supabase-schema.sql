-- AI Automation & Earning Centre Portal — Supabase schema
-- Run in a NEW Supabase project SQL Editor. Enable RLS and add policies before public use.
create table if not exists teams(id text primary key);
insert into teams values ('Team 1'),('Team 2'),('Team 3'),('Team 4'),('Team 5'),('Team 6') on conflict do nothing;
create table if not exists roster(unique_id text primary key,name text not null,gmail text,team text references teams(id));
create table if not exists accounts(unique_id text primary key,name text not null,gmail text not null,whatsapp text,team text references teams(id),details text,password_hash text not null,status text check(status in('pending','approved','rejected')) default 'pending',created_at timestamptz default now());
create table if not exists announcements(id bigint generated always as identity primary key,team text default 'সবাই',title text not null,body text not null,created_at timestamptz default now());
create table if not exists assignments(id bigint generated always as identity primary key,team text references teams(id),type text check(type in('HW','Classwork')),title text not null,deadline date,note text,created_at timestamptz default now());
create table if not exists submissions(assignment_id bigint references assignments(id),unique_id text,student_status text check(student_status in('Yes','No')),reason text,proof text,created_at timestamptz default now(),primary key(assignment_id,unique_id));
create table if not exists attendance(class_date date,team text,unique_id text,present boolean not null,primary key(class_date,unique_id));
alter table roster enable row level security;
alter table accounts enable row level security;
alter table announcements enable row level security;
alter table assignments enable row level security;
alter table submissions enable row level security;
alter table attendance enable row level security;
-- Policies must be written with Supabase Auth (admin role + student unique_id claim) before exposing anon key.
