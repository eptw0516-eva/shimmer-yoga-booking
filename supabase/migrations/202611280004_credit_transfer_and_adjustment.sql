alter table public.user_packages
  add column if not exists initial_credits integer,
  add column if not exists purchase_amount integer,
  add column if not exists unit_price integer,
  add column if not exists shareable boolean not null default false;

create table if not exists public.package_credit_transactions (
  id uuid primary key default gen_random_uuid(),
  package_id uuid references public.user_packages(id) on delete set null,
  user_id uuid not null references public.profiles(id) on delete cascade,
  delta_credits integer not null,
  transaction_type text not null,
  note text,
  recipient_user_id uuid references public.profiles(id) on delete set null,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

alter table public.package_credit_transactions enable row level security;
drop policy if exists "users view own credit transactions" on public.package_credit_transactions;
create policy "users view own credit transactions" on public.package_credit_transactions
  for select using (user_id = auth.uid() or recipient_user_id = auth.uid() or public.is_admin_or_instructor());

create or replace function public.adjust_member_credits(p_user_id uuid, p_delta integer, p_note text default null)
returns public.user_packages
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.user_packages;
  remaining integer;
begin
  if not public.is_admin_or_instructor() then
    raise exception 'NOT_AUTHORIZED';
  end if;
  if p_delta = 0 then
    raise exception 'DELTA_MUST_NOT_BE_ZERO';
  end if;

  if p_delta > 0 then
    select * into target
    from public.user_packages
    where user_id = p_user_id and status = 'active'
      and valid_until >= current_date
    order by valid_until desc, created_at desc
    limit 1
    for update;

    if found then
      update public.user_packages
      set total_credits = total_credits + p_delta,
          remaining_credits = remaining_credits + p_delta,
          initial_credits = coalesce(initial_credits, total_credits)
      where id = target.id
      returning * into target;
    else
      insert into public.user_packages (
        user_id,total_credits,remaining_credits,valid_until,status,
        plan_name,plan_type,initial_credits,shareable,note
      ) values (
        p_user_id,p_delta,p_delta,(current_date + interval '1 year')::date,'active',
        '管理員調整票券','count_package',p_delta,false,coalesce(p_note,'管理員調整堂數')
      ) returning * into target;
    end if;
  else
    remaining := -p_delta;
    for target in
      select * from public.user_packages
      where user_id = p_user_id and status = 'active'
        and remaining_credits > 0
      order by valid_until, created_at
      for update
    loop
      if remaining <= 0 then exit; end if;
      if target.remaining_credits >= remaining then
        update public.user_packages
        set remaining_credits = remaining_credits - remaining
        where id = target.id
        returning * into target;
        remaining := 0;
      else
        remaining := remaining - target.remaining_credits;
        update public.user_packages
        set remaining_credits = 0
        where id = target.id
        returning * into target;
      end if;
    end loop;
    if remaining > 0 then raise exception 'INSUFFICIENT_CREDITS'; end if;
    select * into target
    from public.user_packages
    where user_id = p_user_id
    order by created_at desc limit 1;
  end if;

  insert into public.package_credit_transactions (
    package_id,user_id,delta_credits,transaction_type,note,created_by
  ) values (
    target.id,p_user_id,p_delta,'admin_adjust',p_note,auth.uid()
  );

  return target;
end;
$$;

revoke all on function public.adjust_member_credits(uuid, integer, text) from public;
grant execute on function public.adjust_member_credits(uuid, integer, text) to authenticated;

create or replace function public.transfer_package_credits(p_package_id uuid, p_recipient_phone text, p_credits integer)
returns public.user_packages
language plpgsql
security definer
set search_path = public
as $$
declare
  source_package public.user_packages;
  recipient public.profiles;
  recipient_package public.user_packages;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHORIZED'; end if;
  if p_credits <= 0 then raise exception 'INVALID_CREDIT_AMOUNT'; end if;

  select * into source_package
  from public.user_packages
  where id = p_package_id
  for update;
  if not found then raise exception 'PACKAGE_NOT_FOUND'; end if;
  if source_package.user_id <> auth.uid()
     and not (source_package.shared_with_phones @> array[coalesce((select phone from public.profiles where id = auth.uid()), '')]) then
    raise exception 'NOT_PACKAGE_OWNER';
  end if;
  if source_package.remaining_credits < p_credits then raise exception 'INSUFFICIENT_CREDITS'; end if;

  select * into recipient
  from public.profiles
  where replace(phone,' ','') = replace(p_recipient_phone,' ','')
  limit 1;
  if not found then raise exception 'RECIPIENT_NOT_FOUND'; end if;
  if recipient.id = source_package.user_id then raise exception 'RECIPIENT_IS_OWNER'; end if;

  update public.user_packages
  set remaining_credits = remaining_credits - p_credits
  where id = source_package.id
  returning * into source_package;

  select * into recipient_package
  from public.user_packages
  where user_id = recipient.id and status = 'active'
    and valid_until = source_package.valid_until
  order by created_at desc limit 1
  for update;

  if found then
    update public.user_packages
    set total_credits = total_credits + p_credits,
        remaining_credits = remaining_credits + p_credits
    where id = recipient_package.id
    returning * into recipient_package;
  else
    insert into public.user_packages (
      user_id,total_credits,remaining_credits,valid_until,status,
      plan_name,plan_type,initial_credits,shareable,note
    ) values (
      recipient.id,p_credits,p_credits,source_package.valid_until,'active',
      coalesce(source_package.plan_name,source_package.package_name,'轉移堂數票券'),
      coalesce(source_package.plan_type,'count_package'),p_credits,true,
      '由會員轉移堂數建立'
    ) returning * into recipient_package;
  end if;

  insert into public.package_credit_transactions (
    package_id,user_id,delta_credits,transaction_type,note,recipient_user_id,created_by
  ) values (
    source_package.id,source_package.user_id,-p_credits,'transfer_out',
    '轉移給 '||coalesce(recipient.full_name,recipient.phone),recipient.id,auth.uid()
  );
  insert into public.package_credit_transactions (
    package_id,user_id,delta_credits,transaction_type,note,recipient_user_id,created_by
  ) values (
    recipient_package.id,recipient.id,p_credits,'transfer_in',
    '由會員轉移取得堂數',source_package.user_id,auth.uid()
  );

  return recipient_package;
end;
$$;

revoke all on function public.transfer_package_credits(uuid, text, integer) from public;
grant execute on function public.transfer_package_credits(uuid, text, integer) to authenticated;

notify pgrst, 'reload schema';
