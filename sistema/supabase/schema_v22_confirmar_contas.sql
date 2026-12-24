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
