-- ============================================================================
-- Aqua Club — v17: conta de gestão (admin) + login por telemóvel ou e-mail
-- SQL Editor → New query → colar TUDO → Run. Pode correr várias vezes.
--
-- 1) Crie primeiro o utilizador em Authentication → Users → Add user
--    E-mail: gestoraquaclub@gmail.com
--    Auto Confirm User: LIGADO
--    Palavra-passe: a que combinou (não fica neste ficheiro)
-- 2) Depois corra este SQL.
-- ============================================================================

create or replace function public.handle_new_staff() returns trigger
language plpgsql security definer set search_path = public as $$
declare cores text[] := array['#00A8FF','#FFB400','#16A34A','#E11D48','#7C3AED','#0891B2','#EA580C','#DB2777'];
        em text := lower(coalesce(new.email, ''));
        nome text := left(coalesce(nullif(trim(new.raw_user_meta_data->>'name'), ''), split_part(coalesce(new.email, 'cliente'), '@', 1)), 60);
        tel text := nullif(left(trim(coalesce(new.raw_user_meta_data->>'phone', '')), 20), '');
        eh_gestor boolean := em in ('gestoraquaclub@gmail.com');
        eh_equipa boolean := em like '%@staff.aquaclub.mz' or em like '%@aquaclub.co.mz' or eh_gestor;
begin
  if eh_equipa then
    insert into public.staff (user_id, name, email, phone, role, active, color, job, title)
    values (
      new.id, nome, new.email, tel,
      case when eh_gestor then 'admin' else 'waiter' end,
      eh_gestor,
      cores[1 + floor(random() * array_length(cores, 1))::int],
      case when eh_gestor then 'manager' else 'cashier' end,
      case when eh_gestor then 'Gestão Aqua Club' else null end
    )
    on conflict do nothing;
  else
    insert into public.customers (user_id, name, email, phone)
    values (new.id, nome, coalesce(new.email, ''), coalesce(tel, ''))
    on conflict (user_id) do nothing;
  end if;
  return new;
end $$;

-- Liga o perfil admin ao utilizador Auth (depois de Add user).
insert into public.staff (user_id, name, email, role, active, color, job, title)
select u.id,
       coalesce(nullif(trim(u.raw_user_meta_data->>'name'), ''), 'Gestão Aqua Club'),
       u.email,
       'admin',
       true,
       '#0A0A0A',
       'manager',
       'Gestão Aqua Club'
  from auth.users u
 where lower(u.email) = 'gestoraquaclub@gmail.com'
   and not exists (select 1 from public.staff s where s.user_id = u.id);

update public.staff
   set role = 'admin',
       active = true,
       job = 'manager',
       title = coalesce(nullif(title, ''), 'Gestão Aqua Club'),
       name = coalesce(nullif(trim(name), ''), 'Gestão Aqua Club'),
       email = 'gestoraquaclub@gmail.com'
 where user_id in (select id from auth.users where lower(email) = 'gestoraquaclub@gmail.com')
    or lower(coalesce(email, '')) = 'gestoraquaclub@gmail.com';

delete from public.customers
 where user_id in (select id from auth.users where lower(email) = 'gestoraquaclub@gmail.com');

-- Resolve o e-mail da ficha a partir do telemóvel (login por contacto).
create or replace function public.staff_auth_email(p_phone text)
returns text
language plpgsql stable security definer set search_path = public as $$
declare em text;
        digits text := public.mz_phone(p_phone);
begin
  if digits is null or char_length(digits) < 8 then return null; end if;
  select s.email into em
    from public.staff s
   where s.active
     and s.email is not null
     and public.mz_phone(s.phone) = digits
   limit 1;
  return em;
end $$;

revoke all on function public.staff_auth_email(text) from public;
grant execute on function public.staff_auth_email(text) to anon, authenticated;

notify pgrst, 'reload schema';
