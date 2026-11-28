-- Safely group existing repeated classes into course periods.
-- Existing one-off classes remain standalone.
insert into public.course_periods (
  title, course_name, course_type, mode, start_date, end_date, weekdays,
  start_time, duration_minutes, instructor_id, instructor_name, instructor_bio,
  room, capacity, level, description, booking_modes, sales_mode, status
)
select
  c.title,
  c.title,
  c.course_type,
  'fixed_weekday',
  min((c.start_time at time zone 'Asia/Taipei')::date),
  max((c.start_time at time zone 'Asia/Taipei')::date),
  array(select distinct extract(dow from (c2.start_time at time zone 'Asia/Taipei')::date)::integer
        from public.classes c2
        where c2.period_id is null
          and c2.title = c.title
          and c2.instructor_id is not distinct from c.instructor_id
          and c2.room is not distinct from c.room
          and c2.level is not distinct from c.level
          and extract(epoch from (c2.end_time-c2.start_time))::integer
              = extract(epoch from (c.end_time-c.start_time))::integer),
  to_char(c.start_time at time zone 'Asia/Taipei', 'HH24:MI'),
  round(extract(epoch from (c.end_time-c.start_time))/60)::integer,
  c.instructor_id,
  c.instructor_name,
  c.instructor_bio,
  c.room,
  c.capacity,
  c.level,
  c.description,
  array['single','multi','period'],
  'count_package',
  'active'
from public.classes c
where c.period_id is null
  and not exists (
    select 1 from public.course_periods p
    where p.title = c.title
      and p.instructor_id is not distinct from c.instructor_id
      and p.room is not distinct from c.room
      and p.level is not distinct from c.level
      and p.start_time = to_char(c.start_time at time zone 'Asia/Taipei', 'HH24:MI')
  )
group by
  c.title,c.course_type,c.instructor_id,c.instructor_name,c.instructor_bio,
  c.room,c.capacity,c.level,c.description,c.start_time,c.end_time
having count(*) > 1;

update public.classes c
set period_id = p.id
from public.course_periods p
where c.period_id is null
  and p.title = c.title
  and p.instructor_id is not distinct from c.instructor_id
  and p.room is not distinct from c.room
  and p.level is not distinct from c.level
  and p.start_time = to_char(c.start_time at time zone 'Asia/Taipei', 'HH24:MI')
  and p.duration_minutes = round(extract(epoch from (c.end_time-c.start_time))/60)::integer;

notify pgrst, 'reload schema';
