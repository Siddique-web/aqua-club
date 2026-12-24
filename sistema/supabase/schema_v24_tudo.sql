-- Aqua Club v24: um só Run — contas (iCloud/email) + Aceitar chamados + tempo real
-- SQL Editor → New query → colar TUDO → Run.

-- ============================================================================
-- Aqua Club — v21: cadeia completa cliente → nuvem → Aceitar / Concluir
-- SQL Editor → colar TUDO → Run. Pode correr várias vezes.
-- Substitui e completa v18 + v19 + v20 para os chamados.
-- ============================================================================

create or replace function public.mesa_digits(p text)
returns int language sql immutable as $$
  select nullif(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '')::int;
$$;

create or replace function public.norm_call_reason(p text)
returns text language sql immutable as $$
  select case lower(trim(coalesce(p, '')))
    when 'conta' then 'request_bill'
    when 'request_bill' then 'request_bill'
    when 'duvida' then 'menu_question'
    when 'menu_question' then 'menu_question'
    when 'pedido' then 'new_order'
    when 'new_order' then 'new_order'
    when 'urgente' then 'urgent_other'
    when 'urgent_other' then 'urgent_other'
    when 'waiter' then 'urgent_other'
    else null
  end;
$$;

-- Mesa 2 no site = tables.code '2' (v5) ou 'Mesa-02-…'
create or replace function public.pick_table(p_table text)
returns public.tables language plpgsql stable set search_path = public as $$
declare t public.tables%rowtype;
        digits text := regexp_replace(coalesce(p_table, ''), '\D', '', 'g');
        n int;
begin
  if p_table is not null and length(trim(p_table)) > 0 then
    select * into t from public.tables where code = trim(p_table) limit 1;
    if found then return t; end if;
  end if;
  if digits <> '' then
    n := digits::int;
    select * into t from public.tables
     where public.mesa_digits(code) = n and code ~* '^Mesa-'
     order by code limit 1;
    if found then return t; end if;
    select * into t from public.tables where code = digits limit 1;
    if found then return t; end if;
  end if;
  select * into t from public.tables where code = 'recinto' limit 1;
  if found then return t; end if;
  select * into t from public.tables order by code limit 1;
  return t;
end $$;

create or replace function public.create_call(p_table text, p_reason text, p_note text default null, p_device text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare t public.tables%rowtype;
        existing uuid; new_id uuid;
        dev text := left(nullif(trim(coalesce(p_device, '')), ''), 64);
        why text := coalesce(public.norm_call_reason(p_reason), p_reason);
        me uuid := auth.uid();
        who uuid;
        n int;
begin
  if why is null or why not in ('request_bill','menu_question','new_order','urgent_other') then
    raise exception 'Motivo inválido.' using errcode = '22023';
  end if;

  t := public.pick_table(p_table);
  if t.id is null then raise exception 'Esta mesa não existe no sistema.' using errcode = '22023'; end if;

  n := public.mesa_digits(t.code);
  if n is not null and n >= 1 and me is not null
     and not exists (select 1 from public.staff s where s.user_id = me) then
    who := public.mesa_ocupada_por(n);
    if who is not null and who is distinct from me then
      raise exception 'MESA_OCUPADA' using errcode = 'P0001';
    end if;
  end if;

  select id into existing from public.waiter_calls
   where public.mesa_digits(table_code) is not distinct from n
     and reason = why and status in ('pending','accepted')
     and (customer_user_id is null or customer_user_id = me or me is null)
   order by created_at desc limit 1;
  if existing is not null then return existing; end if;

  if n is not null then
    select id into existing from public.waiter_calls
     where table_id = t.id and reason = why and status in ('pending','accepted')
       and (customer_user_id is null or customer_user_id = me or me is null)
     order by created_at desc limit 1;
    if existing is not null then return existing; end if;
  end if;

  if dev is not null and (select count(*) from public.waiter_calls
                           where device_id = dev and created_at > now() - interval '10 minutes') >= 6 then
    raise exception 'Demasiados chamados seguidos. Aguarde um momento.' using errcode = '54000';
  end if;

  insert into public.waiter_calls (table_id, table_code, zone, reason, note, status, device_id, customer_user_id)
  values (t.id, t.code, t.zone, why, nullif(left(trim(coalesce(p_note, p_table, '')), 140), ''), 'pending', dev, me)
  returning id into new_id;
  return new_id;
end $$;

drop policy if exists calls_staff_update on public.waiter_calls;
create policy calls_staff_update on public.waiter_calls
  for update to authenticated
  using (public.is_staff())
  with check (public.is_staff());

drop policy if exists calls_guest_track on public.waiter_calls;
create policy calls_guest_track on public.waiter_calls
  for select to anon, authenticated
  using (created_at > now() - interval '12 hours');

create or replace function public.accept_call(p_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare s public.staff%rowtype;
begin
  select * into s from public.staff where user_id = auth.uid() and active;
  if not found then raise exception 'Sem permissão.' using errcode = '42501'; end if;
  if exists (
    select 1 from public.waiter_calls
     where id = p_id and status in ('accepted','completed')
       and accepted_by_user is not distinct from s.user_id
  ) then return true; end if;
  update public.waiter_calls
     set status = 'accepted', accepted_by_user = s.user_id, accepted_by_id = s.id,
         accepted_by_name = s.name, accepted_at = now()
   where id = p_id and status = 'pending';
  return found;
end $$;

create or replace function public.complete_call(p_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Sem permissão.' using errcode = '42501'; end if;
  update public.waiter_calls set status = 'completed', completed_at = now()
   where id = p_id and status = 'accepted'
     and (accepted_by_user = auth.uid() or public.is_admin());
  if found then return true; end if;
  return exists (select 1 from public.waiter_calls where id = p_id and status = 'completed');
end $$;

create or replace function public.release_call(p_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Sem permissão.' using errcode = '42501'; end if;
  update public.waiter_calls
     set status = 'pending', accepted_by_user = null, accepted_by_id = null,
         accepted_by_name = null, accepted_at = null, released_count = released_count + 1
   where id = p_id and status = 'accepted'
     and (accepted_by_user = auth.uid() or public.is_admin());
  return found;
end $$;

drop function if exists public.staff_set_call(text, uuid, text, text, text);

create or replace function public.staff_set_call(
  p_action text,
  p_id uuid default null,
  p_table text default null,
  p_reason text default null,
  p_note text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s public.staff%rowtype;
        rec public.waiter_calls%rowtype;
        t public.tables%rowtype;
        why text := public.norm_call_reason(p_reason);
        digits text := regexp_replace(coalesce(p_table, ''), '\D', '', 'g');
        n int;
        act text := lower(trim(coalesce(p_action, '')));
        new_id uuid;
begin
  select * into s from public.staff where user_id = auth.uid() and active;
  if not found then
    raise exception 'Sem permissão.' using errcode = '42501';
  end if;
  if act not in ('accept', 'complete', 'release') then
    raise exception 'Acção inválida.' using errcode = '22023';
  end if;

  if p_id is not null then
    select * into rec from public.waiter_calls where id = p_id;
  end if;

  if rec.id is null and digits <> '' and why is not null then
    n := digits::int;
    select c.* into rec
      from public.waiter_calls c
     where public.mesa_digits(c.table_code) = n
       and c.reason = why
       and c.status in ('pending', 'accepted')
     order by case c.status when 'pending' then 0 else 1 end, c.created_at desc
     limit 1;
  end if;

  if rec.id is null and act = 'accept' then
    if why is null then why := 'urgent_other'; end if;
    t := public.pick_table(p_table);
    if t.id is null then
      return jsonb_build_object('ok', false, 'error', 'Não há mesas no sistema.');
    end if;
    insert into public.waiter_calls (table_id, table_code, zone, reason, note, status, device_id, customer_user_id)
    values (t.id, t.code, t.zone, why, nullif(left(trim(coalesce(p_note, p_table, '')), 140), ''), 'pending', null, null)
    returning * into rec;
  end if;

  if rec.id is null then
    return jsonb_build_object('ok', false, 'error', 'Chamado não encontrado.');
  end if;

  new_id := rec.id;

  if act = 'accept' then
    if rec.status in ('accepted', 'completed') and rec.accepted_by_user is not distinct from s.user_id then
      return jsonb_build_object('ok', true, 'id', rec.id, 'status', rec.status, 'by', rec.accepted_by_name);
    end if;
    if rec.status is distinct from 'pending' then
      return jsonb_build_object('ok', false, 'reason', 'taken', 'by', rec.accepted_by_name, 'id', rec.id);
    end if;
    update public.waiter_calls
       set status = 'accepted', accepted_by_user = s.user_id, accepted_by_id = s.id,
           accepted_by_name = s.name, accepted_at = now()
     where id = new_id and status = 'pending';
    select * into rec from public.waiter_calls where id = new_id;
    if rec.status in ('accepted', 'completed') and rec.accepted_by_user is not distinct from s.user_id then
      return jsonb_build_object('ok', true, 'id', rec.id, 'status', rec.status, 'by', rec.accepted_by_name);
    end if;
    return jsonb_build_object('ok', false, 'reason', 'taken', 'by', rec.accepted_by_name, 'id', rec.id);
  end if;

  if act = 'complete' then
    if rec.status = 'completed' then
      return jsonb_build_object('ok', true, 'id', rec.id, 'status', rec.status);
    end if;
    update public.waiter_calls set status = 'completed', completed_at = now()
     where id = new_id and status = 'accepted'
       and (accepted_by_user = s.user_id or public.is_admin());
    select * into rec from public.waiter_calls where id = new_id;
    if rec.status = 'completed' then
      return jsonb_build_object('ok', true, 'id', rec.id, 'status', rec.status);
    end if;
    return jsonb_build_object('ok', false, 'error', 'Não foi possível concluir este chamado.');
  end if;

  update public.waiter_calls
     set status = 'pending', accepted_by_user = null, accepted_by_id = null,
         accepted_by_name = null, accepted_at = null, released_count = released_count + 1
   where id = new_id and status = 'accepted'
     and (accepted_by_user = s.user_id or public.is_admin());
  select * into rec from public.waiter_calls where id = new_id;
  if rec.status = 'pending' then
    return jsonb_build_object('ok', true, 'id', rec.id, 'status', rec.status);
  end if;
  return jsonb_build_object('ok', false, 'error', 'Não foi possível devolver este chamado.');
end $$;

grant execute on function public.pick_table(text) to anon, authenticated;
grant execute on function public.mesa_digits(text) to anon, authenticated;
grant execute on function public.norm_call_reason(text) to anon, authenticated;
grant execute on function public.create_call(text, text, text, text) to anon, authenticated;
grant execute on function public.call_status(uuid) to anon, authenticated;
grant execute on function public.cancel_call(uuid) to anon, authenticated;
grant execute on function public.accept_call(uuid) to authenticated;
grant execute on function public.complete_call(uuid) to authenticated;
grant execute on function public.release_call(uuid) to authenticated;
grant execute on function public.staff_set_call(text, uuid, text, text, text) to authenticated;

notify pgrst, 'reload schema';



-- ============================================================================
-- Aqua Club — v22: contas já criadas entram sem confirmar o e-mail
-- SQL Editor → colar TUDO → Run. Pode correr várias vezes.
--
-- O interruptor «Confirm email» só vale para contas NOVAS.
-- Este script confirma as contas que já existem (iCloud, Gmail, etc.)
-- para poderem Entrar com a palavra-passe que definiram.
-- ============================================================================

-- 1) Confirma todos os utilizadores ainda pendentes
update auth.users
   set email_confirmed_at = coalesce(email_confirmed_at, now()),
       updated_at = now()
 where email_confirmed_at is null
   and deleted_at is null;

-- 2) Garante ficha de cliente (não mexe na equipa)
insert into public.customers (user_id, name, email, phone)
select u.id,
       left(coalesce(nullif(trim(u.raw_user_meta_data->>'name'), ''), split_part(coalesce(u.email, 'cliente'), '@', 1)), 80),
       lower(coalesce(u.email, '')),
       coalesce(nullif(trim(u.raw_user_meta_data->>'phone'), ''), '')
  from auth.users u
 where u.deleted_at is null
   and u.email is not null
   and not exists (select 1 from public.staff s where s.user_id = u.id)
   and not exists (select 1 from public.customers c where c.user_id = u.id);

-- 3) Relatório (aparece em baixo no SQL Editor)
select
  count(*) filter (where email_confirmed_at is not null) as contas_confirmadas,
  count(*) filter (
    where email_confirmed_at is not null
      and (
        lower(email) like '%@icloud.com'
        or lower(email) like '%@me.com'
        or lower(email) like '%@mac.com'
        or lower(email) like '%@privaterelay.appleid.com'
      )
  ) as icloud_ok,
  count(*) filter (where email_confirmed_at is null) as ainda_pendentes
from auth.users
where deleted_at is null;



-- ============================================================================
-- Aqua Club — v23: Aceitar na nuvem + o cliente vê o estado em tempo real
-- SQL Editor → colar TUDO → Run. Pode correr várias vezes.
-- ============================================================================

alter table if exists public.waiter_calls replica identity full;

do $$
begin
  begin
    alter publication supabase_realtime add table public.waiter_calls;
  exception when duplicate_object then null;
  end;
end $$;

drop policy if exists calls_guest_track on public.waiter_calls;
create policy calls_guest_track on public.waiter_calls
  for select to anon, authenticated
  using (created_at > now() - interval '24 hours');

grant execute on function public.create_call(text, text, text, text) to anon, authenticated;
grant execute on function public.call_status(uuid) to anon, authenticated;
grant execute on function public.cancel_call(uuid) to anon, authenticated;
grant execute on function public.accept_call(uuid) to authenticated;
grant execute on function public.complete_call(uuid) to authenticated;
grant execute on function public.release_call(uuid) to authenticated;
grant execute on function public.staff_set_call(text, uuid, text, text, text) to authenticated;

notify pgrst, 'reload schema';

