-- ============================================================================
-- Aqua Club — v18: o cliente que já ocupa a mesa pode chamar o garçom
-- SQL Editor → colar TUDO → Run.
-- O chamado usa a sessão do cliente. Sem sessão não bloqueia com «mesa ocupada».
-- ============================================================================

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
  if n is not null and n >= 1 and me is not null
     and not exists (select 1 from staff s where s.user_id = me) then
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
