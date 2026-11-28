alter table public.classes
  add column if not exists status text not null default 'scheduled',
  add column if not exists cancellation_reason text,
  add column if not exists cancelled_at timestamptz;

alter table public.course_periods
  add column if not exists cancellation_reason text,
  add column if not exists cancelled_at timestamptz;

create or replace function public.cancel_class_instance(p_class_id uuid, p_reason text default null)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  target_class public.classes;
  target_booking record;
  target_package public.user_packages;
begin
  if not public.is_admin_or_instructor() then raise exception 'NOT_AUTHORIZED'; end if;

  select * into target_class from public.classes where id=p_class_id for update;
  if not found then raise exception 'CLASS_NOT_FOUND'; end if;
  if coalesce(target_class.status,'scheduled')='cancelled' then return true; end if;

  update public.classes
  set status='cancelled', cancellation_reason=coalesce(nullif(p_reason,''),'管理員停課'), cancelled_at=now()
  where id=p_class_id;

  for target_booking in
    select * from public.bookings
    where class_id=p_class_id and status in ('confirmed','attended','no_show')
  loop
    update public.bookings
    set status='cancelled', updated_at=now()
    where id=target_booking.id;

    if target_booking.status='confirmed' then
      select * into target_package
      from public.user_packages
      where user_id=target_booking.user_id and status='active'
        and valid_until>=current_date and remaining_credits>=0
      order by valid_until, created_at
      limit 1 for update;
      if found then
        update public.user_packages
        set remaining_credits=remaining_credits+1,
            total_credits=greatest(total_credits, remaining_credits+1)
        where id=target_package.id;
      end if;
    end if;
  end loop;

  update public.class_waitlists
  set status='cancelled'
  where class_id=p_class_id and status='pending';

  update public.classes
  set booked_count=0
  where id=p_class_id;

  return true;
end;
$$;

revoke all on function public.cancel_class_instance(uuid, text) from public;
grant execute on function public.cancel_class_instance(uuid, text) to authenticated;

create or replace function public.truncate_course_period(p_period_id uuid, p_end_date date, p_reason text default null)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  target_period public.course_periods;
  cancelled_count integer:=0;
  target_class public.classes;
begin
  if not public.is_admin_or_instructor() then raise exception 'NOT_AUTHORIZED'; end if;

  select * into target_period from public.course_periods where id=p_period_id for update;
  if not found then raise exception 'PERIOD_NOT_FOUND'; end if;
  if p_end_date < target_period.start_date then raise exception 'INVALID_PERIOD_END_DATE'; end if;

  update public.course_periods
  set end_date=p_end_date,
      cancellation_reason=coalesce(nullif(p_reason,''), cancellation_reason),
      updated_at=now()
  where id=p_period_id;

  for target_class in
    select * from public.classes
    where period_id=p_period_id
      and (start_time at time zone 'Asia/Taipei')::date>p_end_date
      and coalesce(status,'scheduled')!='cancelled'
  loop
    perform public.cancel_class_instance(target_class.id, coalesce(p_reason,'課程期別提前結束'));
    cancelled_count:=cancelled_count+1;
  end loop;

  return cancelled_count;
end;
$$;

revoke all on function public.truncate_course_period(uuid, date, text) from public;
grant execute on function public.truncate_course_period(uuid, date, text) to authenticated;

notify pgrst, 'reload schema';
