alter table public.user_packages
  add column if not exists source_package_name text,
  add column if not exists transferred_from_name text,
  add column if not exists transferred_from_email text,
  add column if not exists transferred_at timestamptz;

-- Shared packages may be read by a registered member whose phone is in shared_with_phones.
drop policy if exists "members read their packages" on public.user_packages;
create policy "members read owned or shared packages" on public.user_packages
  for select using (
    user_id = auth.uid()
    or public.is_admin_or_instructor()
    or shared_with_phones @> array[
      coalesce((select replace(phone, ' ', '') from public.profiles where id = auth.uid()), '')
    ]
  );

create or replace function public.transfer_package_credits(p_package_id uuid, p_recipient_phone text, p_credits integer)
returns public.user_packages
language plpgsql
security definer
set search_path = public
as $$
declare
  source_package public.user_packages;
  sender public.profiles;
  recipient public.profiles;
  recipient_package public.user_packages;
  source_name text;
  sender_name text;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_credits <= 0 then raise exception 'INVALID_CREDIT_AMOUNT'; end if;

  select * into source_package from public.user_packages where id = p_package_id for update;
  if not found then raise exception 'PACKAGE_NOT_FOUND'; end if;
  if source_package.user_id <> auth.uid()
     and not (source_package.shared_with_phones @> array[coalesce((select replace(phone,' ','') from public.profiles where id = auth.uid()), '')]) then
    raise exception 'NOT_PACKAGE_OWNER';
  end if;
  if source_package.remaining_credits < p_credits then raise exception 'INSUFFICIENT_CREDITS'; end if;

  select * into sender from public.profiles where id = auth.uid();
  select * into recipient
  from public.profiles
  where replace(coalesce(phone,''),' ','') = replace(p_recipient_phone,' ','')
  limit 1;
  if not found then raise exception 'RECIPIENT_NOT_FOUND'; end if;
  if recipient.id = auth.uid() then raise exception 'RECIPIENT_IS_OWNER'; end if;

  update public.user_packages
  set remaining_credits = remaining_credits - p_credits
  where id = source_package.id
  returning * into source_package;

  source_name := coalesce(nullif(source_package.package_name,''), nullif(source_package.plan_name,''), '瑜珈堂數票券');
  sender_name := coalesce(nullif(sender.full_name,''), sender.email, '會員');

  insert into public.user_packages (
    user_id,total_credits,remaining_credits,valid_until,status,
    plan_name,plan_type,package_name,initial_credits,shareable,
    source_package_name,transferred_from_name,transferred_from_email,transferred_at,
    purchase_amount,unit_price,plan_description,note
  ) values (
    recipient.id,p_credits,p_credits,source_package.valid_until,'active',
    source_name,coalesce(source_package.plan_type,'count_package'),source_name,p_credits,true,
    source_name,sender_name,sender.email,now(),
    source_package.purchase_amount,source_package.unit_price,source_package.plan_description,
    '由 '||sender_name||' 轉移取得'
  ) returning * into recipient_package;

  insert into public.package_credit_transactions (
    package_id,user_id,delta_credits,transaction_type,note,recipient_user_id,created_by
  ) values (
    source_package.id,source_package.user_id,-p_credits,'transfer_out',
    '轉移給 '||coalesce(recipient.full_name,recipient.phone)||'｜原票券：'||source_name,
    recipient.id,auth.uid()
  );

  insert into public.package_credit_transactions (
    package_id,user_id,delta_credits,transaction_type,note,recipient_user_id,created_by
  ) values (
    recipient_package.id,recipient.id,p_credits,'transfer_in',
    '由 '||sender_name||' 轉移取得｜票券：'||source_name,
    source_package.user_id,auth.uid()
  );

  return recipient_package;
end;
$$;

revoke all on function public.transfer_package_credits(uuid, text, integer) from public;
grant execute on function public.transfer_package_credits(uuid, text, integer) to authenticated;

create or replace function public.book_class(p_class_id uuid, p_user_id uuid)
returns public.bookings
language plpgsql
security definer
set search_path = public
as $$
declare
  locked_class public.classes;
  selected_package public.user_packages;
  created_booking public.bookings;
  member_phone text;
begin
  if auth.uid() is null or (auth.uid() <> p_user_id and not public.is_admin_or_instructor()) then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;
  select * into locked_class from public.classes where id = p_class_id for update;
  if not found then raise exception 'CLASS_NOT_FOUND'; end if;
  if locked_class.booked_count >= locked_class.capacity then raise exception 'CLASS_FULL'; end if;
  if locked_class.start_time <= now() then raise exception 'CLASS_STARTED'; end if;
  if exists (select 1 from public.bookings where user_id = p_user_id and class_id = p_class_id and status = 'confirmed') then
    raise exception 'ALREADY_BOOKED';
  end if;

  select replace(coalesce(phone,''),' ','') into member_phone from public.profiles where id = p_user_id;
  select * into selected_package
  from public.user_packages
  where status = 'active'
    and valid_until >= current_date
    and remaining_credits > 0
    and (
      user_id = p_user_id
      or (
        coalesce(shared_with_phones, '{}'::text[]) @> array[member_phone]
        and coalesce(member_phone,'') <> ''
      )
    )
  order by
    case when user_id = p_user_id then 0 else 1 end,
    valid_until,
    created_at
  limit 1 for update;
  if not found then raise exception 'INSUFFICIENT_CREDITS'; end if;

  update public.user_packages
  set remaining_credits = remaining_credits - 1
  where id = selected_package.id;
  update public.classes set booked_count = booked_count + 1 where id = locked_class.id;
  insert into public.bookings (user_id, class_id, status)
  values (p_user_id, p_class_id, 'confirmed')
  returning * into created_booking;
  return created_booking;
end;
$$;

revoke all on function public.book_class(uuid, uuid) from public;
grant execute on function public.book_class(uuid, uuid) to authenticated;
notify pgrst, 'reload schema';
