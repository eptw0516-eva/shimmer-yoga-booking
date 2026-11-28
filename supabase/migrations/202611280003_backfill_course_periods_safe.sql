-- Backfill repeated legacy classes into period groups.
-- One-off classes remain untouched.
insert into public.course_periods (
  title, course_name, course_type, mode, start_date, end_date, weekdays,
  start_time, duration_minutes, instructor_id, instructor_name, instructor_bio,
  room, capacity, level, description, booking_modes, sales_mode, status
)
select
  g.title,
  g.title,
  g.course_type,
  'fixed_weekday',
  g.start_date,
  g.end_date,
  g.weekdays,
  g.start_time,
  g.duration_minutes,
  g.instructor_id,
  g.instructor_name,
  g.instructor_bio,
  g.room,
  g.capacity,
  g.level,
  g.description,
  array['single','multi','period'],
  'count_package',
  'active'
from (
  select
    c.title,
    c.course_type,
    c.instructor_id,
    min(c.instructor_name) as instructor_name,
    min(c.instructor_bio) as instructor_bio,
    c.room,
    max(c.capacity) as capacity,
    c.level,
    min(c.description) as description,
    min((c.start_time at time zone 'Asia/Taipei')::date) as start_date,
    max((c.start_time at time zone 'Asia/Taipei')::date) as end_date,
    array_agg(distinct extract(dow from (c.start_time at time zone 'Asia/Taipei')::date)::integer) as weekdays,
    to_char(min(c.start_time) at time zone 'Asia/Taipei', 'HH24:MI') as start_time,
    round(avg(extract(epoch from (c.end_time-c.start_time))/60))::integer as duration_minutes,
    count(*) as class_count
  from public.classes c
  where c.period_id is null
  group by
    c.title,c.course_type,c.instructor_id,c.room,c.level
  having count(*) > 1
) g
where not exists (
  select 1 from public.course_periods p
  where p.title = g.title
    and p.instructor_id is not distinct from g.instructor_id
    and p.room is not distinct from g.room
    and p.level is not distinct from g.level
    and p.start_time = g.start_time
);

update public.classes c
set period_id = p.id
from public.course_periods p
where c.period_id is null
  and p.title = c.title
  and p.instructor_id is not distinct from c.instructor_id
  and p.room is not distinct from c.room
  and p.level is not distinct from c.level;

notify pgrst, 'reload schema';
