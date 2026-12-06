-- ============================================================================
-- Aqua Club — v14: esvaziar TODOS os pedidos e chamados
-- SQL Editor → New query → colar TUDO → Run.
-- Não apaga: contas da equipa, clientes Auth, mesas, menu, presença.
-- ============================================================================

truncate table public.order_events restart identity cascade;
truncate table public.waiter_calls restart identity cascade;
truncate table public.orders restart identity cascade;

create or replace function public.it_wipe_ops()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n_orders int; n_calls int; n_events int;
begin
  if not (is_it() or is_admin()) then
    raise exception 'Só a administração pode esvaziar pedidos e chamados.' using errcode = '42501';
  end if;
  select count(*) into n_events from public.order_events;
  select count(*) into n_orders from public.orders;
  select count(*) into n_calls from public.waiter_calls;
  truncate table public.order_events restart identity cascade;
  truncate table public.waiter_calls restart identity cascade;
  truncate table public.orders restart identity cascade;
  return jsonb_build_object('orders', n_orders, 'calls', n_calls, 'events', n_events);
end $$;

revoke all on function public.it_wipe_ops() from public, anon;
grant execute on function public.it_wipe_ops() to authenticated;

notify pgrst, 'reload schema';
