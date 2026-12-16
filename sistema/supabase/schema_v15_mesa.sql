-- ============================================================================
-- Aqua Club — v15: uma mesa, um cliente de cada vez
-- SQL Editor → New query → colar TUDO → Run. Pode correr várias vezes.
-- Pedido e chamado na mesma mesa só pela conta que a ocupa.
-- A mesa liberta-se quando a visita termina (pago+entregue, cancelado,
-- sem chamado activo e sem presença recente).
-- ============================================================================

alter table if exists public.presence add column if not exists table_number int;
alter table if exists public.waiter_calls add column if not exists customer_user_id uuid;

create index if not exists presence_table_seen_idx on public.presence (table_number, last_seen desc);
create index if not exists waiter_calls_table_st_idx on public.waiter_calls (table_code, status);

create or replace function public.mesa_digits(p text)
returns int language sql immutable as $$
  select nullif(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '')::int;
$$;

create or replace function public.mesa_ocupada_por(p_table int)
returns uuid language plpgsql stable security definer set search_path = public as $$
declare uid uuid;
begin
  if p_table is null or p_table < 1 then return null; end if;

  select o.customer_user_id into uid
    from public.orders o
   where public.mesa_digits(o.table_code) = p_table
     and o.customer_user_id is not null
     and o.status is distinct from 'cancelled'
     and not (coalesce(o.status, '') in ('delivered') and coalesce(o.payment_status, '') = 'paid')
   order by o.created_at desc
   limit 1;
  if uid is not null then return uid; end if;

  select c.customer_user_id into uid
    from public.waiter_calls c
   where public.mesa_digits(c.table_code) = p_table
     and c.status in ('pending', 'accepted')
     and c.customer_user_id is not null
   order by c.created_at desc
   limit 1;
  if uid is not null then return uid; end if;

  select p.user_id into uid
    from public.presence p
   where p.kind = 'customer'
     and p.table_number = p_table
     and p.last_seen > now() - interval '4 minutes'
   order by p.last_seen desc
   limit 1;
  return uid;
end $$;

create or replace function public.claim_table(p_table int)
returns boolean language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
        who uuid;
begin
  if me is null then return false; end if;
  if exists (select 1 from public.staff s where s.user_id = me) then return true; end if;
  if p_table is null or p_table < 1 or p_table > 200 then return true; end if;
  who := public.mesa_ocupada_por(p_table);
  if who is not null and who is distinct from me then return false; end if;
  update public.presence
     set table_number = p_table, last_seen = now()
   where user_id = me;
  if not found then
    insert into public.presence (user_id, kind, table_number, last_seen)
    values (me, 'customer', p_table, now())
    on conflict (user_id) do update
      set table_number = excluded.table_number, last_seen = now(), kind = 'customer';
  end if;
  return true;
end $$;

drop function if exists public.heartbeat();
drop function if exists public.heartbeat(int);
create or replace function public.heartbeat(p_table int default null)
returns void language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
        k text := 'customer';
        n text := ''; e text := ''; p text := '';
        mesa int := null;
begin
  if uid is null then return; end if;
  if p_table is not null and p_table between 1 and 200 then mesa := p_table; end if;
  if exists (select 1 from staff s where s.user_id = uid) then
    k := 'staff';
    select s.name, s.email, s.phone into n, e, p from staff s where s.user_id = uid;
  else
    k := 'customer';
    select c.name, c.email, c.phone into n, e, p from customers c where c.user_id = uid;
  end if;
  insert into presence (user_id, kind, name, email, phone, last_seen, table_number)
  values (uid, k, coalesce(n, ''), coalesce(e, ''), coalesce(p, ''), now(), mesa)
  on conflict (user_id) do update
    set kind = excluded.kind,
        name = excluded.name,
        email = excluded.email,
        phone = excluded.phone,
        last_seen = now(),
        table_number = coalesce(excluded.table_number, presence.table_number);
end $$;

revoke all on function public.heartbeat(int) from public;
grant execute on function public.heartbeat(int) to authenticated;
grant execute on function public.claim_table(int) to authenticated;
grant execute on function public.mesa_ocupada_por(int) to authenticated;

create or replace function public.orders_mesa_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare n int;
        who uuid;
        me uuid := auth.uid();
begin
  n := public.mesa_digits(new.table_code);
  if n is null or n < 1 then return new; end if;
  if me is not null and exists (select 1 from staff s where s.user_id = me) then return new; end if;
  who := public.mesa_ocupada_por(n);
  if who is not null and who is distinct from new.customer_user_id and who is distinct from me then
    raise exception 'MESA_OCUPADA' using errcode = 'P0001';
  end if;
  return new;
end $$;

drop trigger if exists orders_mesa_guard_ins on public.orders;
create trigger orders_mesa_guard_ins before insert on public.orders
  for each row execute function public.orders_mesa_guard();

create or replace function create_call(p_table text, p_reason text, p_note text default null, p_device text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare t tables%rowtype; existing uuid; new_id uuid;
        dev text := left(nullif(trim(coalesce(p_device, '')), ''), 64);
        digits text := regexp_replace(coalesce(p_table, ''), '\D', '', 'g');
        me uuid := auth.uid();
        who uuid;
        n int;
begin
  if p_reason is null or p_reason not in ('request_bill','menu_question','new_order','urgent_other') then
    raise exception 'Motivo inválido.' using errcode = '22023';
  end if;

  select * into t from tables where code = p_table limit 1;
  if not found and digits <> '' then
    select * into t from tables where code = digits limit 1;
  end if;
  if not found then
    select * into t from tables where code = 'recinto' limit 1;
  end if;
  if not found then raise exception 'Esta mesa não existe no sistema.' using errcode = '22023'; end if;

  n := public.mesa_digits(t.code);
  if n is not null and n >= 1 and (me is null or not exists (select 1 from staff s where s.user_id = me)) then
    who := public.mesa_ocupada_por(n);
    if who is not null and who is distinct from me then
      raise exception 'MESA_OCUPADA' using errcode = 'P0001';
    end if;
  end if;

  select id into existing from waiter_calls
   where table_id = t.id and reason = p_reason and status in ('pending','accepted')
     and (customer_user_id is null or customer_user_id = me or me is null)
   order by created_at desc limit 1;
  if existing is not null then return existing; end if;

  if dev is not null and (select count(*) from waiter_calls
                           where device_id = dev and created_at > now() - interval '10 minutes') >= 6 then
    raise exception 'Demasiados chamados seguidos. Aguarde um momento.' using errcode = '54000';
  end if;

  insert into waiter_calls (table_id, table_code, zone, reason, note, status, device_id, customer_user_id)
  values (t.id, t.code, t.zone, p_reason, nullif(left(trim(coalesce(p_note, p_table, '')), 140), ''), 'pending', dev, me)
  returning id into new_id;
  return new_id;
end $$;

grant execute on function create_call(text, text, text, text) to anon, authenticated;

notify pgrst, 'reload schema';
