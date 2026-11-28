alter table public.classes
  add column if not exists period_id uuid;

create table if not exists public.course_periods (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  course_name text,
  course_type text not null default '常態課',
  mode text not null default 'fixed_weekday',
  start_date date,
  end_date date,
  weekdays integer[] not null default '{}',
  start_time text,
  duration_minutes integer not null default 60,
  instructor_id uuid references public.profiles(id),
  instructor_name text,
  instructor_bio text,
  room text,
  capacity integer not null default 12,
  level text not null default '初階',
  description text,
  booking_modes text[] not null default array['single','multi','period'],
  sales_mode text not null default 'count_package',
  status text not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

DO $$
BEGIN
  IF NOT EXISTS (
    select 1 from pg_constraint
    where conname = 'classes_period_id_fkey'
      and conrelid = 'public.classes'::regclass
  ) THEN
    alter table public.classes
      add constraint classes_period_id_fkey
      foreign key (period_id) references public.course_periods(id) on delete cascade;
  END IF;
END $$;

create index if not exists classes_period_id_idx on public.classes(period_id);
create index if not exists course_periods_dates_idx on public.course_periods(start_date, end_date);

alter table public.course_periods enable row level security;
drop policy if exists "course periods readable" on public.course_periods;
create policy "course periods readable" on public.course_periods
  for select using (true);
drop policy if exists "staff manage course periods" on public.course_periods;
create policy "staff manage course periods" on public.course_periods
  for all using (public.is_admin_or_instructor())
  with check (public.is_admin_or_instructor());

notify pgrst, 'reload schema';
