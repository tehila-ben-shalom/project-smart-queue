-- Smart Queue: initial schema, RLS and Realtime.
-- Run once on a new Supabase project (SQL Editor, or `supabase db push`).
-- Everything runs in one transaction: if any statement fails, nothing is applied.

begin;

-- ---------------------------------------------------------------------------
-- 1. Types
-- ---------------------------------------------------------------------------

create type public.user_role as enum ('patient', 'staff', 'admin');
create type public.queue_status as enum ('open', 'paused', 'closed');
create type public.ticket_status as enum (
  'waiting', 'called', 'in_service', 'completed', 'no_show', 'cancelled'
);

-- ---------------------------------------------------------------------------
-- 2. Tables
-- ---------------------------------------------------------------------------

create table public.departments (
  id          uuid primary key default gen_random_uuid(),
  name        text not null unique check (char_length(trim(name)) between 1 and 100),
  description text,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- One row per Supabase Auth user, created automatically (see section 4).
create table public.profiles (
  id            uuid primary key references auth.users (id) on delete cascade,
  full_name     text check (char_length(full_name) <= 100),
  phone         text check (phone ~ '^\+?[0-9-]{7,20}$'),
  role          public.user_role not null default 'patient',
  -- The department a staff member works in.
  department_id uuid references public.departments (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

create table public.queues (
  id                  uuid primary key default gen_random_uuid(),
  department_id       uuid not null references public.departments (id) on delete restrict,
  name                text not null check (char_length(trim(name)) between 1 and 100),
  status              public.queue_status not null default 'closed',
  avg_service_minutes integer not null default 10 check (avg_service_minutes between 1 and 480),
  -- Maximum number of waiting patients. NULL means no limit.
  max_waiting         integer check (max_waiting > 0),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  unique (department_id, name)
);

create table public.tickets (
  id            uuid primary key default gen_random_uuid(),
  queue_id      uuid not null references public.queues (id) on delete restrict,
  -- Deleting a user also deletes their tickets.
  patient_id    uuid not null references public.profiles (id) on delete cascade,
  -- Numbering restarts every day in each queue.
  service_date  date not null default ((now() at time zone 'Asia/Jerusalem')::date),
  ticket_number integer not null check (ticket_number > 0),
  status        public.ticket_status not null default 'waiting',
  -- 0 is regular. A higher number is more urgent.
  priority      smallint not null default 0 check (priority between 0 and 10),
  called_at     timestamptz,
  started_at    timestamptz,
  completed_at  timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (queue_id, service_date, ticket_number),
  check (started_at >= called_at),
  check (completed_at >= started_at)
);

-- ---------------------------------------------------------------------------
-- 3. Indexes
-- ---------------------------------------------------------------------------

create index profiles_department_id_idx on public.profiles (department_id);
create index tickets_patient_id_idx on public.tickets (patient_id);

-- Finding the next patient in a queue.
create index tickets_waiting_idx
  on public.tickets (queue_id, service_date, priority desc, ticket_number)
  where status = 'waiting';

-- A patient can hold only one active ticket per queue per day.
create unique index tickets_one_active_per_patient_idx
  on public.tickets (queue_id, patient_id, service_date)
  where status in ('waiting', 'called', 'in_service');

-- ---------------------------------------------------------------------------
-- 4. Helper functions and triggers
-- The "private" schema is not exposed through the Supabase API.
-- ---------------------------------------------------------------------------

create schema private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

-- SECURITY DEFINER lets policies read these tables without RLS recursion.
create function private.current_user_role()
returns public.user_role
language sql stable security definer set search_path = ''
as $$
  select role from public.profiles where id = (select auth.uid());
$$;

create function private.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(private.current_user_role() = 'admin', false);
$$;

-- The caller's department, or NULL when the caller is not staff.
create function private.staff_department_id()
returns uuid
language sql stable security definer set search_path = ''
as $$
  select department_id from public.profiles
  where id = (select auth.uid()) and role = 'staff';
$$;

create function private.is_staff_of_queue(target_queue_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.queues
    where id = target_queue_id
      and department_id = private.staff_department_id()
  );
$$;

-- True when the patient has a ticket in the caller's department.
create function private.is_staff_of_patient(target_patient_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.tickets t
    join public.queues q on q.id = t.queue_id
    where t.patient_id = target_patient_id
      and q.department_id = private.staff_department_id()
  );
$$;

create function private.set_updated_at()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- Creates a profile for each new user. The role is always the default
-- ('patient'): sign-up metadata is user-controlled and must not set it.
create function private.handle_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, left(new.raw_user_meta_data ->> 'full_name', 100));
  return new;
end;
$$;

-- Stops users from promoting themselves. auth.uid() is NULL in the SQL Editor
-- and for the service role, which is how the first admin is appointed.
create function private.protect_profile_role()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if (new.role is distinct from old.role
      or new.department_id is distinct from old.department_id)
     and auth.uid() is not null
     and not private.is_admin()
  then
    raise exception 'Only an admin can change role or department'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on all functions in schema private from public;
grant execute on function
  private.current_user_role(),
  private.is_admin(),
  private.staff_department_id(),
  private.is_staff_of_queue(uuid),
  private.is_staff_of_patient(uuid)
to authenticated;

create trigger set_updated_at before update on public.departments
  for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.profiles
  for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.queues
  for each row execute function private.set_updated_at();
create trigger set_updated_at before update on public.tickets
  for each row execute function private.set_updated_at();

create trigger protect_profile_role before update on public.profiles
  for each row execute function private.protect_profile_role();

create trigger on_auth_user_created after insert on auth.users
  for each row execute function private.handle_new_user();

-- Profiles for users that existed before this migration.
insert into public.profiles (id, full_name)
select id, left(raw_user_meta_data ->> 'full_name', 100) from auth.users;

-- ---------------------------------------------------------------------------
-- 5. Table privileges
-- Grants decide which operations are possible at all; RLS decides which rows.
-- Visitors who are not signed in (anon) get no access.
-- ---------------------------------------------------------------------------

revoke all on public.departments, public.profiles, public.queues, public.tickets
  from anon, authenticated;

grant select, insert, update, delete on public.departments, public.queues to authenticated;
grant select on public.profiles to authenticated;
grant update (full_name, phone, role, department_id) on public.profiles to authenticated;
grant select, insert, delete on public.tickets to authenticated;
-- A ticket's owner, queue, date and number cannot be changed after creation.
grant update (status, priority, called_at, started_at, completed_at)
  on public.tickets to authenticated;

grant all on public.departments, public.profiles, public.queues, public.tickets to service_role;

-- ---------------------------------------------------------------------------
-- 6. Row Level Security
-- Anything without a matching policy is denied.
-- ---------------------------------------------------------------------------

alter table public.departments enable row level security;
alter table public.profiles enable row level security;
alter table public.queues enable row level security;
alter table public.tickets enable row level security;

-- departments: signed-in users read, admins manage.
create policy "Signed-in users can view departments"
  on public.departments for select to authenticated
  using (true);

create policy "Admins can manage departments"
  on public.departments for all to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- queues: signed-in users read, staff update their department, admins manage.
create policy "Signed-in users can view queues"
  on public.queues for select to authenticated
  using (true);

create policy "Staff can update queues in their department"
  on public.queues for update to authenticated
  using (department_id = (select private.staff_department_id()))
  with check (department_id = (select private.staff_department_id()));

create policy "Admins can manage queues"
  on public.queues for all to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- profiles: rows are created by trigger and removed with the auth user.
create policy "Users can view permitted profiles"
  on public.profiles for select to authenticated
  using (
    id = (select auth.uid())
    or (select private.is_admin())
    or private.is_staff_of_patient(id)
  );

create policy "Users can update own profile, admins any"
  on public.profiles for update to authenticated
  using (id = (select auth.uid()) or (select private.is_admin()))
  with check (id = (select auth.uid()) or (select private.is_admin()));

-- tickets: patients have read-only access for now. Taking and cancelling a
-- ticket will be added later as database functions, so that the number,
-- priority and status are set by the server and not by the browser.
create policy "Users can view permitted tickets"
  on public.tickets for select to authenticated
  using (
    patient_id = (select auth.uid())
    or (select private.is_admin())
    or private.is_staff_of_queue(queue_id)
  );

create policy "Staff can update tickets in their department"
  on public.tickets for update to authenticated
  using (private.is_staff_of_queue(queue_id))
  with check (private.is_staff_of_queue(queue_id));

create policy "Admins can manage tickets"
  on public.tickets for all to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- ---------------------------------------------------------------------------
-- 7. Realtime
-- Supabase creates the supabase_realtime publication in every project.
-- ---------------------------------------------------------------------------

alter publication supabase_realtime add table public.queues, public.tickets;

commit;
