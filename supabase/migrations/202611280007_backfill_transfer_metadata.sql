-- Backfill transfer metadata for tickets created by earlier transfer logic.
DO $$
DECLARE
  tx record;
  source_package public.user_packages;
  sender public.profiles;
  recipient public.profiles;
  source_name text;
BEGIN
  for tx in
    select *
    from public.package_credit_transactions
    where transaction_type = 'transfer_out'
      and recipient_user_id is not null
  loop
    select * into source_package
    from public.user_packages
    where id = tx.package_id;

    select * into sender
    from public.profiles
    where id = tx.created_by;

    select * into recipient
    from public.profiles
    where id = tx.recipient_user_id;

    source_name := coalesce(
      nullif(source_package.package_name,''),
      nullif(source_package.plan_name,''),
      '瑜珈堂數票券'
    );

    update public.user_packages target
    set
      package_name = case
        when target.package_name is null or target.package_name in ('', '未命名方案') then source_name
        else target.package_name
      end,
      plan_name = coalesce(nullif(target.plan_name,''), source_name),
      source_package_name = coalesce(target.source_package_name, source_name),
      transferred_from_name = coalesce(target.transferred_from_name, sender.full_name, sender.email, '會員'),
      transferred_from_email = coalesce(target.transferred_from_email, sender.email),
      transferred_at = coalesce(target.transferred_at, tx.created_at)
    where target.user_id = tx.recipient_user_id
      and target.status = 'active'
      and target.remaining_credits >= (-tx.delta_credits)
      and coalesce(target.source_package_name,'') = ''
      and (
        target.valid_until = source_package.valid_until
        or target.note = '由會員轉移堂數建立'
      );
  end loop;
END $$;

notify pgrst, 'reload schema';
