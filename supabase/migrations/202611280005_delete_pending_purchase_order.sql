create or replace function public.delete_pending_purchase_order(p_order_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  target_order public.purchase_orders;
begin
  if not public.is_admin_or_instructor() then
    raise exception 'NOT_AUTHORIZED' using errcode = '42501';
  end if;

  select * into target_order
  from public.purchase_orders
  where id = p_order_id
  for update;

  if not found then
    raise exception 'ORDER_NOT_FOUND';
  end if;
  if target_order.status <> 'pending_review' then
    raise exception 'ORDER_ALREADY_REVIEWED';
  end if;

  delete from public.purchase_orders where id = p_order_id;
  return true;
end;
$$;

revoke all on function public.delete_pending_purchase_order(uuid) from public;
grant execute on function public.delete_pending_purchase_order(uuid) to authenticated;

notify pgrst, 'reload schema';
