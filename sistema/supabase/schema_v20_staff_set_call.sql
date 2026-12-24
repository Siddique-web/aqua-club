-- ============================================================================
-- Aqua Club — v20: a equipa aceita / conclui / devolve qualquer chamado
-- SQL Editor → colar TUDO → Run. Pode correr várias vezes.
-- Se o chamado só existir no telemóvel, cria-o na nuvem e aceita de seguida.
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
    if why is null then
      why := 'urgent_other';
    end if;
    select * into t from public.tables where code = coalesce(nullif(p_table, ''), digits) limit 1;
    if not found and digits <> '' then
      select * into t from public.tables where public.mesa_digits(code) = digits::int limit 1;
    end if;
    if not found then
      select * into t from public.tables where code = 'recinto' limit 1;
    end if;
    if not found then
      select * into t from public.tables order by code limit 1;
    end if;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'Não há mesas no sistema.');
    end if;
    insert into public.waiter_calls (table_id, table_code, zone, reason, note, status, device_id, customer_user_id)
    values (
      t.id, t.code, t.zone, why,
      nullif(left(trim(coalesce(p_note, p_table, '')), 140), ''),
      'pending', null, null
    )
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
       set status = 'accepted',
           accepted_by_user = s.user_id,
           accepted_by_id = s.id,
           accepted_by_name = s.name,
           accepted_at = now()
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
    update public.waiter_calls
       set status = 'completed', completed_at = now()
     where id = new_id
       and status = 'accepted'
       and (accepted_by_user = s.user_id or public.is_admin());
    select * into rec from public.waiter_calls where id = new_id;
    if rec.status = 'completed' then
      return jsonb_build_object('ok', true, 'id', rec.id, 'status', rec.status);
    end if;
    return jsonb_build_object('ok', false, 'error', 'Não foi possível concluir este chamado.');
  end if;

  update public.waiter_calls
     set status = 'pending', accepted_by_user = null, accepted_by_id = null,
         accepted_by_name = null, accepted_at = null,
         released_count = released_count + 1
   where id = new_id
     and status = 'accepted'
     and (accepted_by_user = s.user_id or public.is_admin());
  select * into rec from public.waiter_calls where id = new_id;
  if rec.status = 'pending' then
    return jsonb_build_object('ok', true, 'id', rec.id, 'status', rec.status);
  end if;
  return jsonb_build_object('ok', false, 'error', 'Não foi possível devolver este chamado.');
end $$;

revoke all on function public.staff_set_call(text, uuid, text, text, text) from public, anon;
grant execute on function public.staff_set_call(text, uuid, text, text, text) to authenticated;
grant execute on function public.norm_call_reason(text) to authenticated;

notify pgrst, 'reload schema';
