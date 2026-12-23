-- ============================================================================
-- Aqua Club — v19: aceitar chamado (quem clica Aceitar fica com ele)
-- SQL Editor → colar TUDO → Run. Pode correr várias vezes.
-- Se já estava aceite por si, conta como sucesso (não diz «outro colega»).
-- ============================================================================

drop policy if exists calls_staff_update on public.waiter_calls;
create policy calls_staff_update on public.waiter_calls
  for update to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create or replace function public.accept_call(p_id uuid)
returns boolean
language plpgsql security definer set search_path = public as $$
declare s public.staff%rowtype;
        rec public.waiter_calls%rowtype;
begin
  select * into s from public.staff where user_id = auth.uid() and active;
  if not found then
    raise exception 'Sem permissão.' using errcode = '42501';
  end if;

  select * into rec from public.waiter_calls where id = p_id;
  if not found then
    return false;
  end if;

  if rec.status in ('accepted', 'completed') and rec.accepted_by_user is not distinct from s.user_id then
    return true;
  end if;

  if rec.status is distinct from 'pending' then
    return false;
  end if;

  update public.waiter_calls
     set status = 'accepted',
         accepted_by_user = s.user_id,
         accepted_by_id = s.id,
         accepted_by_name = s.name,
         accepted_at = now()
   where id = p_id and status = 'pending';

  if found then return true; end if;

  select * into rec from public.waiter_calls where id = p_id;
  return rec.status in ('accepted', 'completed') and rec.accepted_by_user is not distinct from s.user_id;
end $$;

create or replace function public.complete_call(p_id uuid)
returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Sem permissão.' using errcode = '42501'; end if;
  update public.waiter_calls
     set status = 'completed', completed_at = now()
   where id = p_id
     and status = 'accepted'
     and (accepted_by_user = auth.uid() or public.is_admin());
  if found then return true; end if;
  return exists (
    select 1 from public.waiter_calls
     where id = p_id and status = 'completed'
       and (accepted_by_user = auth.uid() or public.is_admin())
  );
end $$;

create or replace function public.release_call(p_id uuid)
returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Sem permissão.' using errcode = '42501'; end if;
  update public.waiter_calls
     set status = 'pending', accepted_by_user = null, accepted_by_id = null,
         accepted_by_name = null, accepted_at = null,
         released_count = released_count + 1
   where id = p_id
     and status = 'accepted'
     and (accepted_by_user = auth.uid() or public.is_admin());
  return found;
end $$;

revoke all on function public.accept_call(uuid) from public, anon;
revoke all on function public.complete_call(uuid) from public, anon;
revoke all on function public.release_call(uuid) from public, anon;
grant execute on function public.accept_call(uuid) to authenticated;
grant execute on function public.complete_call(uuid) to authenticated;
grant execute on function public.release_call(uuid) to authenticated;

notify pgrst, 'reload schema';
