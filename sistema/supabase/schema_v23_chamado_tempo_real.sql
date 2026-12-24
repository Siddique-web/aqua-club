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
